/*
 * Mock of the RAP OData V4 service ZUI_EXPLBL_O4 for local development.
 *
 * It mimics the subset of the service the app uses:
 *   GET  <root>/Item?$filter=...          custom entity ZC_EXPLBL_ITEM
 *   GET  <root>/Printer?$filter=...       ZC_EXPLBL_PRINTER (Z table ZEXPLBL_PRN)
 *   GET  <root>/Warehouse, <root>/Country value helps
 *   GET  <root>/PrintRequest              ZC_EXPLBL_PRINTREQUEST (request log)
 *   POST <root>/PrintRequest/<ns>.submitPrint   static action, one call per product
 *
 * Backend validations mirror ZBP_R_EXPLBL_PRINTREQUEST so negative tests can be
 * run locally. Printers ending in "-02" fail on the first attempt (simulated
 * BarTender rejection) and succeed on retry, to exercise controlled retry.
 */
"use strict";

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const SERVICE_ROOT = "/sap/opu/odata4/sap/zui_explbl_o4/srvd/sap/zui_explbl/0001/";
const ACTION_NS = "com.sap.gateway.srvd.zui_explbl.v0001";
const CSRF_TOKEN = "mock-csrf-token";

// Plant holidays used for the factory-calendar simulation (YYYY-MM-DD).
const HOLIDAYS = ["2026-10-12", "2026-11-11", "2026-11-26", "2026-12-25"];

const SHIP_TO_ADDRESS = {
  "17100001": { street: "Bay Street", houseNo: "220", street2: "Suite 1400", city: "Toronto", region: "ON", postalCode: "M5J 2W4", country: "CA" },
  "17100002": { street: "Av. Constitucion", houseNo: "1500", street2: "", city: "Monterrey", region: "NL", postalCode: "64000", country: "MX" },
  "17100003": { street: "Shibaura", houseNo: "3-4-1", street2: "Minato-ku", city: "Tokyo", region: "13", postalCode: "108-0023", country: "JP" },
  "17100004": { street: "Teheran-ro", houseNo: "152", street2: "Gangnam-gu", city: "Seoul", region: "11", postalCode: "06236", country: "KR" },
  "17200001": { street: "Bay Street", houseNo: "220", street2: "Suite 1400", city: "Toronto", region: "ON", postalCode: "M5J 2W4", country: "CA" }
};
const SHIP_FROM_ADDRESS = {
  "1710": { houseNo: "4100", street: "Delphi Pike", city: "Delphi", region: "IN", postalCode: "46923", country: "US" },
  "1720": { houseNo: "900", street: "Commerce St", city: "Dallas", region: "TX", postalCode: "75202", country: "US" }
};

function loadData() {
  return JSON.parse(fs.readFileSync(path.join(__dirname, "data.json"), "utf8"));
}

/** Parses the limited $filter grammar produced by model/DataService.js. */
function parseFilter(filter) {
  const conditions = [];
  if (!filter) {
    return conditions;
  }
  const re = /(\w+)\s+(eq|ge|le)\s+(?:'((?:[^']|'')*)'|([\w.-]+))/g;
  let m;
  while ((m = re.exec(filter)) !== null) {
    const value = m[3] !== undefined ? m[3].replace(/''/g, "'") : m[4];
    conditions.push({ field: m[1], op: m[2], value: value === "true" ? true : value === "false" ? false : value });
  }
  const reContains = /contains\((\w+),'((?:[^']|'')*)'\)/g;
  while ((m = reContains.exec(filter)) !== null) {
    conditions.push({ field: m[1], op: "contains", value: m[2].replace(/''/g, "'") });
  }
  return conditions;
}

/** eq conditions on the same field are OR'ed; everything else is AND'ed. */
function applyFilter(rows, filter) {
  const conditions = parseFilter(filter);
  const eqByField = {};
  const ranges = [];
  conditions.forEach((c) => {
    if (c.op === "eq") {
      (eqByField[c.field] = eqByField[c.field] || []).push(c.value);
    } else {
      ranges.push(c);
    }
  });
  return rows.filter((row) =>
    Object.keys(eqByField).every((f) => eqByField[f].some((v) => String(row[f]) === String(v))) &&
    ranges.every((c) => {
      if (c.op === "contains") {
        return String(row[c.field] || "").toLowerCase().includes(String(c.value).toLowerCase());
      }
      return c.op === "ge" ? row[c.field] >= c.value : row[c.field] <= c.value;
    })
  );
}

function isWorkingDay(d) {
  const day = d.getUTCDay();
  return day !== 0 && day !== 6 && !HOLIDAYS.includes(d.toISOString().slice(0, 10));
}

/** Production date minus one working day (DATE_CONVERT_TO_FACTORYDATE, correct_option '-'). */
function minusOneWorkingDay(isoDate) {
  if (!isoDate) {
    return "";
  }
  const d = new Date(isoDate + "T00:00:00Z");
  do {
    d.setUTCDate(d.getUTCDate() - 1);
  } while (!isWorkingDay(d));
  return d.toISOString().slice(0, 10);
}

function formatAddress(a) {
  return [[a.houseNo, a.street].filter(Boolean).join(" "), a.street2, a.city, [a.region, a.postalCode].filter(Boolean).join(" "), a.country]
    .filter(Boolean)
    .join(", ");
}

function businessError(res, code, message, target) {
  sendJson(res, 400, { error: { code, message, target: target || "", details: [] } });
}

function sendJson(res, status, body) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json;odata.metadata=minimal");
  res.setHeader("OData-Version", "4.0");
  res.end(JSON.stringify(body));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = "";
    req.on("data", (chunk) => (data += chunk));
    req.on("end", () => {
      try {
        resolve(data ? JSON.parse(data) : {});
      } catch (e) {
        reject(e);
      }
    });
    req.on("error", reject);
  });
}

const requestLog = [];

function submitPrint(data, params, user) {
  const labelType = params.LabelType;
  const items = data.Item;
  const item = items.find((i) => i.Delivery === params.Delivery && i.DeliveryItem === params.DeliveryItem);
  const warehouse = data.Warehouse.find((w) => w.Warehouse === params.Plant);

  // ---- Consistency checks (FS 12.6) – same order as the ABAP behavior implementation
  if (!item) {
    return { error: ["EXPLBL/010", `Delivery ${params.Delivery} item ${params.DeliveryItem} not found or not authorized`] };
  }
  if (labelType !== "USDA_STAMP" && labelType !== "BILINGUAL_LABEL") {
    return { error: ["EXPLBL/011", `Unknown label type ${labelType}`] };
  }
  if (!Number.isInteger(params.LabelQuantity) || params.LabelQuantity <= 0) {
    return { error: ["EXPLBL/012", `Label QTY for material ${item.Material} must be a positive whole number`] };
  }
  if (!warehouse) {
    return { error: ["EXPLBL/013", `Plant ${params.Plant} is not valid`] };
  }
  const printType = labelType === "USDA_STAMP" ? "01" : "02";
  const printer = data.Printer.find((p) => p.Warehouse === params.Plant && p.PrintType === printType && p.PrinterName === params.PrinterName);
  if (!printer) {
    return { error: ["EXPLBL/014", `Printer ${params.PrinterName} is not configured for plant ${params.Plant} and label type ${labelType}`] };
  }
  if (labelType === "USDA_STAMP" && !item.CertificateNumber) {
    return { error: ["EXPLBL/015", `Delivery ${item.Delivery}: Certificate Number (Z006) is missing. Maintain it via Edit Delivery.`] };
  }
  if (!item.EarliestProductionDate || !item.LatestProductionDate || !item.EarliestExpirationDate || !item.LatestExpirationDate) {
    return { error: ["EXPLBL/016", `Delivery ${item.Delivery}, material ${item.Material}: production/expiration dates are missing`] };
  }
  if (item.EarliestProductionDate > item.LatestProductionDate || item.EarliestExpirationDate > item.LatestExpirationDate) {
    return { error: ["EXPLBL/017", `Delivery ${item.Delivery}, material ${item.Material}: date range is inconsistent`] };
  }
  if (labelType === "BILINGUAL_LABEL" && !warehouse.EstablishmentNumber) {
    return { error: ["EXPLBL/018", `Plant ${params.Plant}: establishment number (address field BUILDING) is blank. Bilingual printing is blocked.`] };
  }

  // ---- Build the JSON request (FS "JSON request envelope and integration")
  const requestId = crypto.randomUUID();
  const batches = item.Batches ? Array.from(new Set(item.Batches.split(","))).sort() : [];
  const envelope = {
    RequestID: requestId,
    ParentRequestID: params.ParentRequestId || null,
    TimestampUTC: new Date().toISOString(),
    SourceSystem: "S4H_MOCK",
    UserID: user,
    ActionName: labelType === "USDA_STAMP" ? "PRINT_USDA_STAMPS" : "PRINT_BILINGUAL_LABELS",
    LabelType: labelType,
    Plant: params.Plant,
    Warehouse: item.Warehouse,
    PrinterName: params.PrinterName,
    TransportationUnit: item.TransportationUnit,
    LabelQuantity: params.LabelQuantity,
    ItemSequence: params.ItemSequence || 1
  };
  let body;
  if (labelType === "USDA_STAMP") {
    body = {
      outboundDelivery: item.Delivery,
      batches,
      certificateNumber: item.CertificateNumber,
      earliestProductionDate: item.EarliestProductionDate,
      latestProductionDate: item.LatestProductionDate,
      earliestExpirationDate: item.EarliestExpirationDate,
      latestExpirationDate: item.LatestExpirationDate,
      country: item.ShipToCountry
    };
  } else {
    const shipTo = SHIP_TO_ADDRESS[item.ShipToParty] || {};
    body = {
      shipFromPlantName: warehouse.PlantName,
      shipFromAddress: formatAddress(SHIP_FROM_ADDRESS[params.Plant] || {}),
      establishmentNumber: warehouse.EstablishmentNumber,
      productID: item.Material,
      description: item.MaterialDescription,
      earliestProductionDate: item.EarliestProductionDate,
      latestProductionDate: item.LatestProductionDate,
      earliestProductionDateMinus1WorkingDay: minusOneWorkingDay(item.EarliestProductionDate),
      latestProductionDateMinus1WorkingDay: minusOneWorkingDay(item.LatestProductionDate),
      earliestExpirationDate: item.EarliestExpirationDate,
      latestExpirationDate: item.LatestExpirationDate,
      batches,
      shipToName: item.ShipToName,
      shipToAddress: formatAddress(shipTo)
    };
  }
  const payload = Object.assign({}, envelope, { [labelType === "USDA_STAMP" ? "usdaLabel" : "bilingualLabel"]: body });

  // ---- Simulated Integration Suite / BarTender call
  const fails = /-02$/.test(params.PrinterName) && !params.ParentRequestId;
  const entry = {
    RequestId: requestId,
    ParentRequestId: params.ParentRequestId || "",
    Status: fails ? "Failed" : "Completed",
    CorrelationId: fails ? "" : "CPI-" + crypto.randomBytes(6).toString("hex").toUpperCase(),
    Message: fails ? `BarTender rejected the request: printer ${params.PrinterName} is offline` : `Sent ${params.LabelQuantity} label(s) to ${params.PrinterName}`,
    LabelType: labelType,
    Plant: params.Plant,
    PrinterName: params.PrinterName,
    Delivery: item.Delivery,
    DeliveryItem: item.DeliveryItem,
    Material: item.Material,
    LabelQuantity: params.LabelQuantity,
    DefaultQuantity: item.LabelQuantity,
    CreatedBy: user,
    CreatedAt: envelope.TimestampUTC,
    Payload: JSON.stringify(payload, null, 2)
  };
  requestLog.push(entry);
  // Like RAP: the action result is built before the save sequence calls
  // Integration Suite, so it still carries status "New".
  return { entry: Object.assign({}, entry, { Status: "New", CorrelationId: "", Message: "" }) };
}

module.exports = function ({ log }) {
  log.info("Mock backend for ZUI_EXPLBL_O4 active at " + SERVICE_ROOT);
  return async function (req, res, next) {
    const url = new URL(req.url, "http://localhost");
    if (!url.pathname.startsWith(SERVICE_ROOT)) {
      return next();
    }
    const resource = url.pathname.slice(SERVICE_ROOT.length);
    const data = loadData();
    const user = "JDIXON";

    if ((req.headers["x-csrf-token"] || "").toLowerCase() === "fetch") {
      res.setHeader("x-csrf-token", CSRF_TOKEN);
    }

    try {
      if (req.method === "HEAD" || (req.method === "GET" && resource === "")) {
        res.statusCode = 200;
        return res.end();
      }
      const keyMatch = /^PrintRequest\(([0-9a-f-]{36})\)$/.exec(resource);
      if (req.method === "GET" && keyMatch) {
        const found = requestLog.find((e) => e.RequestId === keyMatch[1]);
        return found ? sendJson(res, 200, found) : sendJson(res, 404, { error: { code: "404", message: "Request not found" } });
      }
      if (req.method === "GET") {
        const set = resource === "PrintRequest" ? requestLog : data[resource];
        if (!set) {
          return sendJson(res, 404, { error: { code: "404", message: `Resource ${resource} not found` } });
        }
        // Small artificial latency so busy indicators are visible.
        await new Promise((r) => setTimeout(r, 250));
        return sendJson(res, 200, { value: applyFilter(set, url.searchParams.get("$filter")) });
      }
      if (req.method === "POST" && resource === `PrintRequest/${ACTION_NS}.submitPrint`) {
        if (req.headers["x-csrf-token"] !== CSRF_TOKEN) {
          res.setHeader("x-csrf-token", "Required");
          return sendJson(res, 403, { error: { code: "403", message: "CSRF token validation failed" } });
        }
        const params = await readBody(req);
        await new Promise((r) => setTimeout(r, 300));
        const result = submitPrint(data, params, user);
        if (result.error) {
          return businessError(res, result.error[0], result.error[1]);
        }
        return sendJson(res, 200, result.entry);
      }
      return sendJson(res, 405, { error: { code: "405", message: "Not supported by mock" } });
    } catch (e) {
      log.error(e);
      return sendJson(res, 500, { error: { code: "500", message: e.message } });
    }
  };
};

// Exported for unit tests.
module.exports.minusOneWorkingDay = minusOneWorkingDay;
module.exports.applyFilter = applyFilter;

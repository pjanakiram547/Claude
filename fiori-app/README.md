# zexplbl: USDA & Bilingual Label Printing (SAPUI5)

This is the freestyle SAPUI5 app for FS **RA-094**. Users search EWM transportation units and outbound deliveries, review the TU → Delivery → Product hierarchy, adjust label quantities, and send USDA Stamp or Bilingual Label requests (through SAP Integration Suite) to BarTender.

![Results](../docs/screenshots/01-results.png)

## Run locally (mock backend)

```bash
npm install
npm start          # http://localhost:8080/index.html
npm test           # unit tests (tree building, validation, filters, factory calendar)
```

`ui5 serve` loads OpenUI5 from npm. The custom middleware `mock/middleware.js` simulates the RAP service `ZUI_EXPLBL_O4` with the data in `mock/data.json`.

Test scenarios built into the mock data:

| Scenario | How |
|----------|-----|
| USDA blocked, Z006 missing | Delivery `8007654401` (Unassigned Deliveries) |
| Blocked, no production/expiration dates | Delivery `8007654402` |
| BarTender rejection, then controlled retry | Printer `USDA-PRN-02` or `BL-PRN-02`: fails first, succeeds on Retry Failed |
| Bilingual blocked, blank establishment number | Plant `1720` |
| Plant change reloads printers | Change Plant 1710 → 1720 |
| Search restriction (FS 12.8) | Search with no TU, delivery or GI date |

Search by TU `TU1000456789`, by delivery `8007654321`, or by GI date range 11/01/2026 – 11/30/2026 for warehouse 1710.

## Connect to a real system

1. Activate the backend from `../abap` and publish the service binding `ZUI_EXPLBL_O4`.
2. Remove the `customMiddleware` entry from `ui5.yaml`. Add a proxy instead, for example `fiori-tools-proxy` from `@sap/ux-ui5-tooling`, with `backend: [{ path: /sap, url: https://<s4host> }]`.
3. Set the launchpad intent for **Edit Delivery** in `webapp/manifest.json › sap.ui5.config.editDeliveryTarget`. The value there is a placeholder (see FS review B3).

## Deploy

Run `ui5 build`, then deploy to the ABAP repository as BSP `ZEXPLBL`, for example with `npx fiori deploy` from `@sap/ux-ui5-tooling`. Create a launchpad catalog containing a tile and the target mapping for semantic object `ExportLabel`, action `print`.

On the S/4HANA SAPUI5 runtime, **Export** uses `sap.ui.export`. That library ships with SAPUI5 only, not OpenUI5, so Export shows an information message when run locally.

## Structure

```
webapp/
  manifest.json            app descriptor (service URL, Edit Delivery target, default warehouse)
  Component.js             creates the DataService
  view/App.view.xml        DynamicPage: filter header, TreeTable, print-options footer
  view/PrintResult.fragment.xml  per-product result, JSON viewer, Retry Failed
  controller/App.controller.js
  model/DataService.js     OData V4 access (fetch, CSRF token, action + re-read)
  model/TreeBuilder.js     flat rows -> TU/Delivery/Product tree
  model/Validator.js       FS 12.6 consistency checks (client side)
  model/formatter.js
  i18n/i18n.properties
mock/                      local mock of the RAP service
test/unit.test.js          node unit tests
```

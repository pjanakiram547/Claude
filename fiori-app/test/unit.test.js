/*
 * Node-based unit tests for the framework-independent logic
 * (tree building, validation, filter building, mock backend helpers).
 * Run: npm test
 */
"use strict";
const assert = require("assert");
const path = require("path");

// Minimal sap.ui.define shim: captures the module factory.
function loadUi5Module(file, deps) {
	let factory;
	global.sap = { ui: { define: (d, f) => { factory = typeof d === "function" ? d : f; } } };
	delete require.cache[require.resolve(file)];
	require(file);
	return factory.apply(null, deps || []);
}

const TreeBuilder = loadUi5Module(path.join(__dirname, "../webapp/model/TreeBuilder.js"));
const Validator = loadUi5Module(path.join(__dirname, "../webapp/model/Validator.js"));
function BaseObjectStub() {}
BaseObjectStub.extend = (name, proto) => { const C = proto.constructor; Object.assign(C.prototype, proto); return C; };
BaseObjectStub.call = () => {};
const DataService = loadUi5Module(path.join(__dirname, "../webapp/model/DataService.js"), [BaseObjectStub]);
const mock = require("../mock/middleware.js");
const data = require("../mock/data.json");

let passed = 0;
function test(name, fn) {
	try { fn(); passed++; console.log("  ok  " + name); }
	catch (e) { console.error("  FAIL " + name + "\n       " + e.message); process.exitCode = 1; }
}

console.log("TreeBuilder");
test("groups TU -> delivery -> product; unassigned last", () => {
	const rows = data.Item.filter((r) => r.Warehouse === "1710");
	const tree = TreeBuilder.build(rows);
	assert.deepStrictEqual(tree.nodes.map((n) => n.TransportationUnit), ["TU1000456789", "TU1000456790", ""]);
	assert.strictEqual(tree.tuCount, 2);
	assert.strictEqual(tree.deliveryCount, 5);
	assert.strictEqual(tree.productCount, 8);
	assert.strictEqual(tree.nodes[0].deliveryCount, 2);
	assert.strictEqual(tree.nodes[0].productCount, 4);
	assert.ok(tree.nodes[2].unassigned);
});
test("delivery owns certificate & country; product keeps default qty", () => {
	const tree = TreeBuilder.build(data.Item);
	const dlv = tree.nodes[0].nodes[0];
	assert.strictEqual(dlv.CertificateNumber, "MPQ-123456");
	assert.strictEqual(dlv.ShipToCountry, "CA");
	const prd = dlv.nodes[0];
	assert.strictEqual(prd.type, "PRD");
	assert.strictEqual(prd.DefaultQuantity, 30);
	assert.strictEqual(prd.Print, false);
});
test("products() flattens and sortProducts sorts within deliveries", () => {
	const tree = TreeBuilder.build(data.Item);
	TreeBuilder.sortProducts(tree.nodes, "LabelQuantity", true);
	const d = tree.nodes[0].nodes[1];
	assert.deepStrictEqual(d.nodes.map((p) => p.LabelQuantity), [35, 25]);
	assert.strictEqual(TreeBuilder.products(tree.nodes).length, data.Item.length);
});

console.log("Validator");
const base = () => TreeBuilder.products(TreeBuilder.build(data.Item).nodes);
test("positive whole numbers", () => {
	assert.ok(Validator.isPositiveWholeNumber("30"));
	assert.ok(Validator.isPositiveWholeNumber(1));
	["0", "-1", "2.5", "", "abc", null].forEach((v) => assert.ok(!Validator.isPositiveWholeNumber(v), String(v)));
});
test("no selection / no printer is blocked", () => {
	const msgs = Validator.validate(base(), Validator.USDA, { plant: "1710", printer: "" });
	assert.ok(msgs.some((m) => /printer/i.test(m.message)));
	assert.ok(msgs.some((m) => /at least one product/i.test(m.message)));
});
test("USDA requires Z006 certificate; Bilingual does not", () => {
	const products = base();
	const p = products.find((x) => x.Delivery === "8007654401");
	p.Print = true;
	assert.ok(Validator.validate(products, Validator.USDA, { plant: "1710", printer: "P" }).some((m) => /Certificate/.test(m.message)));
	assert.deepStrictEqual(Validator.validate(products, Validator.BILINGUAL, { plant: "1710", printer: "P" }), []);
});
test("missing dates and invalid qty are reported per row", () => {
	const products = base();
	const p = products.find((x) => x.Delivery === "8007654402");
	p.Print = true;
	p.LabelQuantity = "0";
	const msgs = Validator.validate(products, Validator.BILINGUAL, { plant: "1710", printer: "P" });
	assert.ok(msgs.some((m) => /Label QTY/.test(m.message) && m.product === p));
	assert.ok(msgs.some((m) => /production dates are missing/.test(m.message)));
});

console.log("DataService.buildFilter");
test("multi-values OR'ed, ranges, contains, escaping", () => {
	const f = DataService.buildFilter({
		Warehouse: "1710", Delivery: ["1", "2"], TransportationUnit: [], GoodsIssueDate: { ge: "2026-11-01", le: "2026-11-30" },
		ShipToName: { contains: "O'Neil" }, ShipToCountry: ""
	});
	assert.strictEqual(f, "Warehouse eq '1710' and (Delivery eq '1' or Delivery eq '2') and GoodsIssueDate ge 2026-11-01 and GoodsIssueDate le 2026-11-30 and contains(ShipToName,'O''Neil')");
});
test("mock backend understands the generated filter", () => {
	const f = DataService.buildFilter({ Warehouse: "1710", Delivery: ["8007654321", "8007654330"], ShipToName: { contains: "pacific" } });
	const rows = mock.applyFilter(data.Item, f);
	assert.deepStrictEqual(Array.from(new Set(rows.map((r) => r.Delivery))), ["8007654330"]);
});

console.log("Factory calendar (minus one working day)");
test("Monday -> previous Friday", () => assert.strictEqual(mock.minusOneWorkingDay("2026-10-05"), "2026-10-02"));
test("skips plant holiday (Tue after Columbus Day -> Fri)", () => assert.strictEqual(mock.minusOneWorkingDay("2026-10-13"), "2026-10-09"));
test("mid-week", () => assert.strictEqual(mock.minusOneWorkingDay("2026-10-28"), "2026-10-27"));

console.log(`\n${passed} passed${process.exitCode ? ", some FAILED" : ""}`);

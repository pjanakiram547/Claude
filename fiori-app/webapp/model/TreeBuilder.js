sap.ui.define([], function () {
	"use strict";

	var UNASSIGNED = "";

	/**
	 * Converts the flat rows of custom entity ZC_EXPLBL_ITEM into the
	 * Transportation Unit -> Delivery -> Product hierarchy used by the TreeTable.
	 * Deliveries without a TU are grouped under "Unassigned Deliveries" (last).
	 *
	 * @param {object[]} aRows flat item rows from the backend
	 * @returns {{nodes: object[], tuCount: int, deliveryCount: int, productCount: int}} tree
	 */
	function build(aRows) {
		var mTu = {};
		var aTuOrder = [];
		var iDeliveries = 0;

		aRows.forEach(function (oRow) {
			var sTu = oRow.TransportationUnit || UNASSIGNED;
			var oTu = mTu[sTu];
			if (!oTu) {
				oTu = mTu[sTu] = {
					type: "TU",
					key: "TU:" + sTu,
					TransportationUnit: sTu,
					unassigned: sTu === UNASSIGNED,
					deliveryCount: 0,
					productCount: 0,
					nodes: [],
					_deliveries: {}
				};
				aTuOrder.push(sTu);
			}
			var oDlv = oTu._deliveries[oRow.Delivery];
			if (!oDlv) {
				oDlv = oTu._deliveries[oRow.Delivery] = {
					type: "DLV",
					key: "DLV:" + oRow.Delivery,
					TransportationUnit: sTu,
					Delivery: oRow.Delivery,
					Warehouse: oRow.Warehouse,
					CertificateNumber: oRow.CertificateNumber || "",
					ShipToCountry: oRow.ShipToCountry,
					ShipToParty: oRow.ShipToParty,
					ShipToName: oRow.ShipToName,
					GoodsIssueDate: oRow.GoodsIssueDate,
					nodes: []
				};
				oTu.nodes.push(oDlv);
				oTu.deliveryCount++;
				iDeliveries++;
			}
			oDlv.nodes.push(Object.assign({}, oRow, {
				type: "PRD",
				key: "PRD:" + oRow.Delivery + ":" + oRow.DeliveryItem,
				TransportationUnit: sTu,
				DefaultQuantity: oRow.LabelQuantity,
				LabelQuantity: oRow.LabelQuantity,
				Print: false,
				qtyState: "None",
				qtyStateText: "",
				hasError: false
			}));
			oTu.productCount++;
		});

		aTuOrder.sort(function (a, b) {
			if (a === UNASSIGNED) { return 1; }
			if (b === UNASSIGNED) { return -1; }
			return a < b ? -1 : a > b ? 1 : 0;
		});

		var aNodes = aTuOrder.map(function (sTu) {
			var oTu = mTu[sTu];
			delete oTu._deliveries;
			return oTu;
		});

		return {
			nodes: aNodes,
			tuCount: aNodes.filter(function (o) { return !o.unassigned; }).length,
			deliveryCount: iDeliveries,
			productCount: aRows.length
		};
	}

	/** @returns {object[]} all product nodes of the tree, in display order */
	function products(aTuNodes) {
		var aResult = [];
		(aTuNodes || []).forEach(function (oTu) {
			oTu.nodes.forEach(function (oDlv) {
				oDlv.nodes.forEach(function (oPrd) { aResult.push(oPrd); });
			});
		});
		return aResult;
	}

	/** Sorts product rows inside every delivery (deliveries/TUs keep their order). */
	function sortProducts(aTuNodes, sField, bDescending) {
		(aTuNodes || []).forEach(function (oTu) {
			oTu.nodes.forEach(function (oDlv) {
				oDlv.nodes.sort(function (a, b) {
					var va = a[sField], vb = b[sField];
					var r = va < vb ? -1 : va > vb ? 1 : 0;
					return bDescending ? -r : r;
				});
			});
		});
	}

	return { build: build, products: products, sortProducts: sortProducts };
});

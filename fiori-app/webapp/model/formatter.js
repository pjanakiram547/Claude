sap.ui.define([
	"sap/ui/core/format/DateFormat"
], function (DateFormat) {
	"use strict";

	var oIsoFormat = DateFormat.getDateInstance({ pattern: "yyyy-MM-dd" });
	var oDisplayFormat = DateFormat.getDateInstance({ pattern: "MM/dd/yyyy" });

	return {
		/** "2026-10-05" -> "10/05/2026" */
		date: function (sIso) {
			if (!sIso) {
				return "";
			}
			var oDate = oIsoFormat.parse(sIso);
			return oDate ? oDisplayFormat.format(oDate) : sIso;
		},

		nodeIcon: function (sType) {
			return { TU: "sap-icon://shipping-status", DLV: "sap-icon://document-text" }[sType] || "";
		},

		/** First column text for each hierarchy level. */
		nodeTitle: function (sType, sTu, sDelivery, sMaterial) {
			var oBundle = this.getOwnerComponent().getModel("i18n").getResourceBundle();
			if (sType === "TU") {
				return sTu ? oBundle.getText("tuNode", [sTu]) : oBundle.getText("unassignedNode");
			}
			if (sType === "DLV") {
				return oBundle.getText("deliveryNode", [sDelivery]);
			}
			return sMaterial;
		},

		/** Second column text for TU and delivery rows. */
		nodeInfo: function (sType, iDeliveries, iProducts, sCountry, sDescription) {
			var oBundle = this.getOwnerComponent().getModel("i18n").getResourceBundle();
			if (sType === "TU") {
				return oBundle.getText("tuInfo", [iDeliveries, iProducts]);
			}
			if (sType === "DLV") {
				return oBundle.getText("deliveryInfo", [sCountry || "-"]);
			}
			return sDescription;
		}
	};
});

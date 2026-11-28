sap.ui.define([], function () {
	"use strict";

	var USDA = "USDA_STAMP";
	var BILINGUAL = "BILINGUAL_LABEL";

	/** @returns {boolean} true for a positive whole number (number or numeric string) */
	function isPositiveWholeNumber(vValue) {
		var s = String(vValue === undefined || vValue === null ? "" : vValue).trim();
		return /^[0-9]+$/.test(s) && parseInt(s, 10) > 0;
	}

	/**
	 * Client-side consistency checks (FS 12.6) before any request is sent.
	 * The backend repeats all of them; this only gives immediate feedback.
	 *
	 * @param {object[]} aProducts product nodes (all rows; only Print === true are checked)
	 * @param {string} sLabelType USDA_STAMP | BILINGUAL_LABEL
	 * @param {{plant: string, printer: string}} oContext footer selections
	 * @returns {{type: string, message: string, product: object|null}[]} messages; empty = OK
	 */
	function validate(aProducts, sLabelType, oContext) {
		var aMessages = [];
		var aSelected = aProducts.filter(function (p) { return p.Print; });

		if (!oContext.plant) {
			aMessages.push({ type: "Error", message: "Select a plant.", product: null });
		}
		if (!oContext.printer) {
			aMessages.push({
				type: "Error",
				message: sLabelType === USDA ? "Select a USDA printer." : "Select a Bilingual printer.",
				product: null
			});
		}
		if (!aSelected.length) {
			aMessages.push({ type: "Error", message: "Select at least one product row for printing.", product: null });
		}

		aSelected.forEach(function (p) {
			var sWhere = "Delivery " + p.Delivery + ", material " + p.Material + ": ";
			if (!isPositiveWholeNumber(p.LabelQuantity)) {
				aMessages.push({ type: "Error", message: sWhere + "Label QTY must be a positive whole number.", product: p });
			}
			if (sLabelType === USDA && !String(p.CertificateNumber || "").trim()) {
				aMessages.push({
					type: "Error",
					message: sWhere + "Certificate Number (Z006) is missing. Use Edit Delivery to maintain it.",
					product: p
				});
			}
			if (!p.EarliestProductionDate || !p.LatestProductionDate) {
				aMessages.push({ type: "Error", message: sWhere + "production dates are missing.", product: p });
			} else if (p.EarliestProductionDate > p.LatestProductionDate) {
				aMessages.push({ type: "Error", message: sWhere + "oldest production date is later than newest.", product: p });
			}
			if (!p.EarliestExpirationDate || !p.LatestExpirationDate) {
				aMessages.push({ type: "Error", message: sWhere + "expiration dates are missing.", product: p });
			} else if (p.EarliestExpirationDate > p.LatestExpirationDate) {
				aMessages.push({ type: "Error", message: sWhere + "expiration date range is inconsistent.", product: p });
			}
			if (!p.ShipToCountry) {
				aMessages.push({ type: "Error", message: sWhere + "ship-to country is missing.", product: p });
			}
		});
		return aMessages;
	}

	return {
		USDA: USDA,
		BILINGUAL: BILINGUAL,
		isPositiveWholeNumber: isPositiveWholeNumber,
		validate: validate
	};
});

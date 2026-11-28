sap.ui.define([
	"sap/ui/base/Object"
], function (BaseObject) {
	"use strict";

	var ACTION_NS = "com.sap.gateway.srvd.zui_explbl.v0001";

	function quote(sValue) {
		return "'" + String(sValue).replace(/'/g, "''") + "'";
	}

	/**
	 * Builds an OData V4 $filter string.
	 * @param {object} mCriteria field -> value | value[] (eq, OR'ed) |
	 *   {ge: x, le: y} (range) | {contains: x}
	 * @returns {string} the filter expression, or "" when empty
	 */
	function buildFilter(mCriteria) {
		var aParts = [];
		Object.keys(mCriteria).forEach(function (sField) {
			var vValue = mCriteria[sField];
			if (vValue === undefined || vValue === null || vValue === "" || (Array.isArray(vValue) && !vValue.length)) {
				return;
			}
			if (Array.isArray(vValue)) {
				var sOr = vValue.map(function (v) { return sField + " eq " + quote(v); }).join(" or ");
				aParts.push(vValue.length > 1 ? "(" + sOr + ")" : sOr);
			} else if (typeof vValue === "object") {
				// Edm.Date literals are not quoted in OData V4.
				if (vValue.ge) { aParts.push(sField + " ge " + vValue.ge); }
				if (vValue.le) { aParts.push(sField + " le " + vValue.le); }
				if (vValue.contains) { aParts.push("contains(" + sField + "," + quote(vValue.contains) + ")"); }
			} else if (typeof vValue === "boolean") {
				aParts.push(sField + " eq " + vValue);
			} else {
				aParts.push(sField + " eq " + quote(vValue));
			}
		});
		return aParts.join(" and ");
	}

	/**
	 * Thin access layer to the RAP OData V4 service ZUI_EXPLBL_O4.
	 * Uses fetch so the tree can be built client-side from the flat custom
	 * entity and each print action can report its own result.
	 */
	var DataService = BaseObject.extend("zexplbl.model.DataService", {
		constructor: function (sServiceUrl) {
			BaseObject.call(this);
			this._sServiceUrl = sServiceUrl.replace(/\/?$/, "/");
			this._sCsrfToken = null;
		},

		read: function (sEntitySet, mCriteria) {
			var sFilter = buildFilter(mCriteria || {});
			var sUrl = this._sServiceUrl + sEntitySet + "?$top=5000" + (sFilter ? "&$filter=" + encodeURIComponent(sFilter) : "");
			return this._request("GET", sUrl).then(function (oBody) {
				return oBody.value;
			});
		},

		/**
		 * Calls the static action PrintRequest/submitPrint for one product row.
		 * Resolves with the logged PrintRequest entity (status Completed/Failed),
		 * rejects with {code, message} on business-validation errors.
		 */
		submitPrint: function (oParameters) {
			var sUrl = this._sServiceUrl + "PrintRequest/" + ACTION_NS + ".submitPrint";
			return this._ensureCsrfToken().then(function () {
				return this._request("POST", sUrl, oParameters);
			}.bind(this)).then(function (oEntry) {
				// The Integration Suite call runs in the RAP save sequence, after the
				// action result was built: re-read the log entry for the final status.
				if (oEntry && oEntry.Status === "New" && oEntry.RequestId) {
					return this._request("GET", this._sServiceUrl + "PrintRequest(" + oEntry.RequestId + ")");
				}
				return oEntry;
			}.bind(this)).catch(function (oError) {
				if (oError.status === 403 && oError.csrfRequired) {
					// Token expired: fetch a fresh one and retry once.
					this._sCsrfToken = null;
					return this._ensureCsrfToken().then(function () {
						return this._request("POST", sUrl, oParameters);
					}.bind(this));
				}
				throw oError;
			}.bind(this));
		},

		_ensureCsrfToken: function () {
			if (this._sCsrfToken) {
				return Promise.resolve(this._sCsrfToken);
			}
			return fetch(this._sServiceUrl, {
				method: "HEAD",
				credentials: "same-origin",
				headers: { "X-CSRF-Token": "Fetch" }
			}).then(function (oResponse) {
				this._sCsrfToken = oResponse.headers.get("X-CSRF-Token");
				return this._sCsrfToken;
			}.bind(this));
		},

		_request: function (sMethod, sUrl, oBody) {
			var mHeaders = { "Accept": "application/json", "OData-Version": "4.0", "OData-MaxVersion": "4.0" };
			if (sMethod !== "GET") {
				mHeaders["Content-Type"] = "application/json";
				mHeaders["X-CSRF-Token"] = this._sCsrfToken || "";
			}
			return fetch(sUrl, {
				method: sMethod,
				credentials: "same-origin",
				headers: mHeaders,
				body: oBody ? JSON.stringify(oBody) : undefined
			}).then(function (oResponse) {
				return oResponse.text().then(function (sText) {
					var oJson = null;
					try {
						oJson = sText ? JSON.parse(sText) : {};
					} catch (e) {
						oJson = null;
					}
					if (!oResponse.ok) {
						var oErr = (oJson && oJson.error) || {};
						throw {
							status: oResponse.status,
							csrfRequired: (oResponse.headers.get("X-CSRF-Token") || "").toLowerCase() === "required",
							code: oErr.code || String(oResponse.status),
							message: oErr.message || oResponse.statusText || "Request failed"
						};
					}
					return oJson;
				});
			});
		}
	});

	DataService.buildFilter = buildFilter;
	return DataService;
});

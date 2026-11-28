sap.ui.define([
	"sap/ui/core/UIComponent",
	"zexplbl/model/DataService"
], function (UIComponent, DataService) {
	"use strict";

	return UIComponent.extend("zexplbl.Component", {
		metadata: {
			manifest: "json",
			interfaces: ["sap.ui.core.IAsyncContentCreation"]
		},

		init: function () {
			UIComponent.prototype.init.apply(this, arguments);
			var sServiceUrl = this.getManifestEntry("/sap.app/dataSources/mainService/uri");
			this._oDataService = new DataService(sServiceUrl);
		},

		/** @returns {zexplbl.model.DataService} backend access for the RAP service ZUI_EXPLBL_O4 */
		getDataService: function () {
			return this._oDataService;
		},

		/** Compact density on desktop, cozy on touch devices. */
		getContentDensityClass: function () {
			return document.body.classList.contains("sapUiSizeCozy") || !sap.ui.require("sap/ui/Device").support.touch
				? "sapUiSizeCompact" : "sapUiSizeCozy";
		}
	});
});

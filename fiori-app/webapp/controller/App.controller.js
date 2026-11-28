sap.ui.define([
	"sap/ui/core/mvc/Controller",
	"sap/ui/core/Fragment",
	"sap/ui/core/format/DateFormat",
	"sap/ui/model/json/JSONModel",
	"sap/m/MessageBox",
	"sap/m/MessageToast",
	"sap/m/MessagePopover",
	"sap/m/MessageItem",
	"sap/m/Token",
	"sap/m/ViewSettingsDialog",
	"sap/m/ViewSettingsItem",
	"sap/m/Dialog",
	"sap/m/Button",
	"sap/m/Text",
	"zexplbl/model/formatter",
	"zexplbl/model/TreeBuilder",
	"zexplbl/model/Validator"
], function (Controller, Fragment, DateFormat, JSONModel, MessageBox, MessageToast, MessagePopover, MessageItem, Token,
	ViewSettingsDialog, ViewSettingsItem, Dialog, Button, Text, formatter, TreeBuilder, Validator) {
	"use strict";

	var oIsoDate = DateFormat.getDateInstance({ pattern: "yyyy-MM-dd" });
	var oTimestamp = DateFormat.getDateTimeInstance({ style: "medium" });

	return Controller.extend("zexplbl.controller.App", {
		formatter: formatter,

		/* =========================================================== */
		/* Lifecycle                                                   */
		/* =========================================================== */

		onInit: function () {
			var oComponent = this.getOwnerComponent();
			this._oBundle = null;
			this._oService = oComponent.getDataService();
			this._oConfig = oComponent.getManifestEntry("/sap.ui5/config") || {};

			this._oViewModel = new JSONModel(this._initialState());
			this._oViewModel.setSizeLimit(5000);
			this.getView().setModel(this._oViewModel, "view");

			this._oMsgModel = new JSONModel({ items: [] });
			this.getView().setModel(this._oMsgModel, "msg");

			this._oResultModel = new JSONModel({ results: [], summary: "", failedCount: 0 });
			this.getView().setModel(this._oResultModel, "result");

			this.getView().addStyleClass(oComponent.getContentDensityClass());
			this._loadValueHelps();
			this._setUserText();
		},

		onExit: function () {
			["_oMessagePopover", "_oViewSettings"].forEach(function (s) {
				if (this[s]) {
					this[s].destroy();
				}
			}.bind(this));
		},

		_initialState: function () {
			return {
				busy: false,
				printing: false,
				searched: false,
				filters: { giFrom: null, giTo: null, warehouse: this._oConfig.defaultWarehouse || "", country: "", shipTo: "" },
				warehouses: [],
				countries: [],
				plant: this._oConfig.defaultWarehouse || "",
				usdaPrinters: [],
				bilingualPrinters: [],
				usdaPrinter: "",
				bilingualPrinter: "",
				tree: { nodes: [], tuCount: 0, deliveryCount: 0, productCount: 0 },
				resultsTitle: "",
				noDataText: "",
				filterSummary: "",
				deliverySelected: false,
				allPrintSelected: false,
				selectedCount: 0,
				statusText: "",
				lastRefreshedText: "",
				userText: "",
				messageButtonType: "Default"
			};
		},

		_text: function (sKey, aArgs) {
			if (!this._oBundle) {
				this._oBundle = this.getOwnerComponent().getModel("i18n").getResourceBundle();
			}
			return this._oBundle.getText(sKey, aArgs);
		},

		_loadValueHelps: function () {
			var oModel = this._oViewModel;
			oModel.setProperty("/resultsTitle", this._text("resultsEmpty"));
			oModel.setProperty("/noDataText", this._text("noData"));
			this._updateStatus();

			Promise.all([this._oService.read("Warehouse"), this._oService.read("Country")]).then(function (aResults) {
				oModel.setProperty("/warehouses", aResults[0]);
				oModel.setProperty("/countries", [{ Country: "", CountryName: this._text("allCountries") }].concat(aResults[1]));
				if (oModel.getProperty("/plant")) {
					this._loadPrinters(oModel.getProperty("/plant"));
				}
			}.bind(this)).catch(function (oError) {
				MessageBox.error(this._text("msgSearchFailed", [oError.message]));
			}.bind(this));
		},

		_setUserText: function () {
			var sName = "Local user";
			try {
				var oContainer = sap.ui.require("sap/ushell/Container") || (window.sap && sap.ushell && sap.ushell.Container);
				if (oContainer && oContainer.getUser) {
					sName = oContainer.getUser().getFullName();
				}
			} catch (e) {
				// standalone mode
			}
			this._oViewModel.setProperty("/userText", this._text("user", [sName]));
		},

		/* =========================================================== */
		/* Search                                                      */
		/* =========================================================== */

		onTokenSubmit: function (oEvent) {
			var oInput = oEvent.getSource();
			var sValue = oInput.getValue();
			// Supports scanner input (Enter after each scan) and several values separated by blanks, commas or semicolons.
			sValue.split(/[\s,;]+/).filter(Boolean).forEach(function (sPart) {
				var sKey = sPart.trim().toUpperCase();
				var bExists = oInput.getTokens().some(function (oToken) { return oToken.getKey() === sKey; });
				if (!bExists) {
					oInput.addToken(new Token({ key: sKey, text: sKey }));
				}
			});
			oInput.setValue("");
		},

		onTokenUpdate: function () {
			// Tokens are read at search time; nothing to sync here.
		},

		_tokens: function (sId) {
			var oInput = this.byId(sId);
			var aValues = oInput.getTokens().map(function (oToken) { return oToken.getKey() || oToken.getText(); });
			if (oInput.getValue().trim()) {
				aValues = aValues.concat(oInput.getValue().split(/[\s,;]+/).filter(Boolean));
			}
			return aValues;
		},

		onWarehouseChange: function () {
			// FS: plant defaults from the shipping warehouse.
			var sWarehouse = this._oViewModel.getProperty("/filters/warehouse");
			if (sWarehouse && sWarehouse !== this._oViewModel.getProperty("/plant")) {
				this._oViewModel.setProperty("/plant", sWarehouse);
				this.onPlantChange();
			}
		},

		onSearch: function () {
			var oModel = this._oViewModel;
			var oFilters = oModel.getProperty("/filters");
			var aTu = this._tokens("tuInput");
			var aDelivery = this._tokens("deliveryInput");
			var sFrom = oFilters.giFrom ? oIsoDate.format(oFilters.giFrom) : "";
			var sTo = oFilters.giTo ? oIsoDate.format(oFilters.giTo) : sFrom;

			this._clearMessages();
			if (!oFilters.warehouse) {
				MessageBox.error(this._text("msgWarehouseRequired"));
				return;
			}
			// FS 12.8: no unrestricted history search.
			if (!aTu.length && !aDelivery.length && !sFrom) {
				MessageBox.warning(this._text("msgCriteriaRequired"));
				return;
			}

			var sShipTo = (oFilters.shipTo || "").trim();
			var mCriteria = {
				Warehouse: oFilters.warehouse,
				TransportationUnit: aTu,
				Delivery: aDelivery,
				GoodsIssueDate: sFrom ? { ge: sFrom, le: sTo } : null,
				ShipToCountry: oFilters.country
			};
			if (sShipTo) {
				if (/^\d+$/.test(sShipTo)) {
					mCriteria.ShipToParty = sShipTo;
				} else {
					mCriteria.ShipToName = { contains: sShipTo };
				}
			}

			this._lastCriteria = mCriteria;
			oModel.setProperty("/filterSummary", [
				this._text("warehouse") + " " + oFilters.warehouse,
				aTu.length ? this._text("tu") + ": " + aTu.join(", ") : "",
				aDelivery.length ? this._text("delivery") + ": " + aDelivery.join(", ") : ""
			].filter(Boolean).join(" | "));
			this._runSearch(mCriteria);
		},

		onRefresh: function () {
			if (this._lastCriteria) {
				this._runSearch(this._lastCriteria);
			}
		},

		_runSearch: function (mCriteria) {
			var oModel = this._oViewModel;
			oModel.setProperty("/busy", true);
			return this._oService.read("Item", mCriteria).then(function (aRows) {
				var oTree = TreeBuilder.build(aRows);
				oModel.setProperty("/tree", oTree);
				oModel.setProperty("/searched", true);
				oModel.setProperty("/allPrintSelected", false);
				oModel.setProperty("/resultsTitle", aRows.length
					? this._text("results", [oTree.tuCount, oTree.deliveryCount, oTree.productCount])
					: this._text("resultsEmpty"));
				oModel.setProperty("/noDataText", this._text("noResults"));
				oModel.setProperty("/lastRefreshedText", this._text("lastRefreshed", [oTimestamp.format(new Date())]));
				this.byId("resultTree").clearSelection();
				this.byId("resultTree").expandToLevel(2);
				this._updateStatus();
				if (!aRows.length) {
					MessageToast.show(this._text("noResults"));
				}
			}.bind(this)).catch(function (oError) {
				MessageBox.error(this._text("msgSearchFailed", [oError.message]));
			}.bind(this)).finally(function () {
				oModel.setProperty("/busy", false);
			});
		},

		onClear: function () {
			["tuInput", "deliveryInput"].forEach(function (sId) {
				this.byId(sId).removeAllTokens();
				this.byId(sId).setValue("");
			}.bind(this));
			var oModel = this._oViewModel;
			var sDefault = this._oConfig.defaultWarehouse || "";
			oModel.setProperty("/filters", { giFrom: null, giTo: null, warehouse: sDefault, country: "", shipTo: "" });
			oModel.setProperty("/tree", { nodes: [], tuCount: 0, deliveryCount: 0, productCount: 0 });
			oModel.setProperty("/searched", false);
			oModel.setProperty("/resultsTitle", this._text("resultsEmpty"));
			oModel.setProperty("/noDataText", this._text("noData"));
			oModel.setProperty("/filterSummary", "");
			oModel.setProperty("/allPrintSelected", false);
			this._lastCriteria = null;
			this._clearMessages();
			this._updateStatus();
			if (sDefault && oModel.getProperty("/plant") !== sDefault) {
				oModel.setProperty("/plant", sDefault);
				this.onPlantChange();
			}
		},

		/* =========================================================== */
		/* Results table                                               */
		/* =========================================================== */

		_selectedNodes: function () {
			var oTable = this.byId("resultTree");
			return oTable.getSelectedIndices().map(function (i) {
				var oContext = oTable.getContextByIndex(i);
				return oContext && oContext.getObject();
			}).filter(Boolean);
		},

		onRowSelectionChange: function () {
			var aDeliveries = this._selectedNodes().filter(function (o) { return o.type === "DLV"; });
			this._oViewModel.setProperty("/deliverySelected", aDeliveries.length === 1);
		},

		onExpandAll: function () {
			this.byId("resultTree").expandToLevel(2);
		},

		onCollapseAll: function () {
			this.byId("resultTree").collapseAll();
		},

		onQtyChange: function (oEvent) {
			var oContext = oEvent.getSource().getBindingContext("view");
			var sValue = oEvent.getParameter("value");
			var bValid = Validator.isPositiveWholeNumber(sValue);
			var iDefault = oContext.getProperty("DefaultQuantity");
			oContext.getModel().setProperty("qtyState", bValid ? (parseInt(sValue, 10) !== iDefault ? "Information" : "None") : "Error", oContext);
			oContext.getModel().setProperty("qtyStateText", bValid ? this._text("qtyOverridden", [iDefault]) : this._text("qtyInvalid"), oContext);
			this._updateStatus();
		},

		onPrintToggle: function () {
			this._updateStatus();
		},

		onPrintAll: function (oEvent) {
			var bSelected = oEvent.getParameter("selected");
			TreeBuilder.products(this._oViewModel.getProperty("/tree/nodes")).forEach(function (p) {
				p.Print = bSelected;
			});
			this._oViewModel.refresh(true);
			this._updateStatus();
		},

		onEditDelivery: function () {
			var aDeliveries = this._selectedNodes().filter(function (o) { return o.type === "DLV"; });
			if (aDeliveries.length !== 1) {
				MessageBox.information(this._text("msgSelectOneDelivery"));
				return;
			}
			var sDelivery = aDeliveries[0].Delivery;
			var oTarget = this._oConfig.editDeliveryTarget;
			var mParams = {};
			mParams[oTarget.parameter] = sDelivery;

			// Standalone (no launchpad): cross-app navigation is not possible.
			if (!(window.sap && sap.ushell && sap.ushell.Container)) {
				MessageBox.information(this._text("msgEditDeliveryStandalone", [sDelivery]));
				return;
			}
			// Opens Maintain Outbound Delivery Orders in a new window (FLP cross-app navigation).
			sap.ui.require(["sap/ushell/Container"], function (Container) {
				Container.getServiceAsync("Navigation").then(function (oNav) {
					return oNav.getHref({ target: { semanticObject: oTarget.semanticObject, action: oTarget.action }, params: mParams }, this.getOwnerComponent());
				}.bind(this)).then(function (sHref) {
					window.open(sHref, "_blank", "noopener");
				});
			}.bind(this), function () {
				MessageBox.information(this._text("msgEditDeliveryStandalone", [sDelivery]));
			}.bind(this));
		},

		onViewSettings: function () {
			if (!this._oViewSettings) {
				this._oViewSettings = new ViewSettingsDialog({
					sortItems: [
						new ViewSettingsItem({ key: "Material", text: this._text("colMaterial"), selected: true }),
						new ViewSettingsItem({ key: "MaterialDescription", text: this._text("colDescription") }),
						new ViewSettingsItem({ key: "EarliestProductionDate", text: this._text("colOldest") }),
						new ViewSettingsItem({ key: "LatestProductionDate", text: this._text("colNewest") }),
						new ViewSettingsItem({ key: "LabelQuantity", text: this._text("colLabelQty") })
					],
					confirm: function (oEvent) {
						var oItem = oEvent.getParameter("sortItem");
						TreeBuilder.sortProducts(this._oViewModel.getProperty("/tree/nodes"), oItem.getKey(), oEvent.getParameter("sortDescending"));
						this._oViewModel.refresh(true);
					}.bind(this)
				});
				this.getView().addDependent(this._oViewSettings);
			}
			this._oViewSettings.open();
		},

		onExport: function () {
			var aRows = TreeBuilder.products(this._oViewModel.getProperty("/tree/nodes"));
			sap.ui.require(["sap/ui/export/Spreadsheet", "sap/ui/export/library"], function (Spreadsheet, exportLibrary) {
				var EdmType = exportLibrary.EdmType;
				var oSheet = new Spreadsheet({
					workbook: {
						columns: [
							{ label: this._text("tu"), property: "TransportationUnit" },
							{ label: this._text("delivery"), property: "Delivery" },
							{ label: this._text("shipToCountry"), property: "ShipToCountry" },
							{ label: this._text("certificate"), property: "CertificateNumber" },
							{ label: this._text("colMaterial"), property: "Material" },
							{ label: this._text("colDescription"), property: "MaterialDescription" },
							{ label: this._text("colOldest"), property: "EarliestProductionDate", type: EdmType.Date, inputFormat: "yyyy-mm-dd" },
							{ label: this._text("colNewest"), property: "LatestProductionDate", type: EdmType.Date, inputFormat: "yyyy-mm-dd" },
							{ label: this._text("colLabelQty"), property: "LabelQuantity", type: EdmType.Number },
							{ label: this._text("colPrint"), property: "Print", type: EdmType.Boolean }
						]
					},
					dataSource: aRows,
					fileName: "ExportLabels.xlsx"
				});
				oSheet.build().finally(function () { oSheet.destroy(); });
			}.bind(this), function () {
				// sap.ui.export ships with SAPUI5 only (not OpenUI5 used for local development).
				MessageBox.error(this._text("msgExportUnavailable"));
			}.bind(this));
		},

		onInfo: function () {
			MessageBox.information(this._text("infoText"), { title: this._text("infoTitle") });
		},

		/* =========================================================== */
		/* Plant / printers                                            */
		/* =========================================================== */

		onPlantChange: function () {
			var oModel = this._oViewModel;
			// FS: changing plant clears and redetermines printer selections.
			oModel.setProperty("/usdaPrinters", []);
			oModel.setProperty("/bilingualPrinters", []);
			oModel.setProperty("/usdaPrinter", "");
			oModel.setProperty("/bilingualPrinter", "");
			var sPlant = oModel.getProperty("/plant");
			if (sPlant) {
				this._loadPrinters(sPlant);
			}
		},

		_loadPrinters: function (sPlant) {
			var oModel = this._oViewModel;
			return this._oService.read("Printer", { Warehouse: sPlant }).then(function (aPrinters) {
				if (oModel.getProperty("/plant") !== sPlant) {
					return; // plant changed again meanwhile
				}
				[["01", "/usdaPrinters", "/usdaPrinter", "USDA"], ["02", "/bilingualPrinters", "/bilingualPrinter", "Bilingual"]]
					.forEach(function (a) {
						var aList = aPrinters.filter(function (p) { return p.PrintType === a[0]; });
						var aDefaults = aList.filter(function (p) { return p.IsDefault; });
						oModel.setProperty(a[1], aList);
						if (aDefaults.length === 1) {
							oModel.setProperty(a[2], aDefaults[0].PrinterName);
						} else if (aDefaults.length > 1) {
							this._addMessage("Error", this._text("msgMultipleDefaults", [a[3], sPlant]));
						} else if (aList.length === 1) {
							oModel.setProperty(a[2], aList[0].PrinterName);
						}
						if (!aList.length) {
							this._addMessage("Warning", a[3] + ": " + this._text("noPrinter", [sPlant]));
						}
					}.bind(this));
			}.bind(this)).catch(function (oError) {
				this._addMessage("Error", this._text("msgPrintersFailed", [oError.message]));
			}.bind(this));
		},

		/* =========================================================== */
		/* Printing                                                    */
		/* =========================================================== */

		onPrintUsda: function () {
			this._print(Validator.USDA, this._oViewModel.getProperty("/usdaPrinter"));
		},

		onPrintBilingual: function () {
			this._print(Validator.BILINGUAL, this._oViewModel.getProperty("/bilingualPrinter"));
		},

		_print: function (sLabelType, sPrinter) {
			var oModel = this._oViewModel;
			var sPlant = oModel.getProperty("/plant");
			var aProducts = TreeBuilder.products(oModel.getProperty("/tree/nodes"));

			this._clearMessages();
			aProducts.forEach(function (p) { p.hasError = false; });

			var aErrors = Validator.validate(aProducts, sLabelType, { plant: sPlant, printer: sPrinter });
			if (aErrors.length) {
				aErrors.forEach(function (m) {
					if (m.product) {
						m.product.hasError = true;
					}
					this._addMessage(m.type, m.message);
				}.bind(this));
				oModel.refresh(true);
				MessageToast.show(this._text("msgValidationFailed", [aErrors.length]));
				this.onMessagePopover();
				return;
			}

			var aSelected = aProducts.filter(function (p) { return p.Print; });
			var aRequests = aSelected.map(function (p, i) {
				return {
					product: p,
					params: {
						LabelType: sLabelType,
						Plant: sPlant,
						PrinterName: sPrinter,
						TransportationUnit: p.TransportationUnit,
						Delivery: p.Delivery,
						DeliveryItem: p.DeliveryItem,
						Material: p.Material,
						LabelQuantity: parseInt(p.LabelQuantity, 10),
						DefaultQuantity: p.DefaultQuantity,
						ItemSequence: i + 1
					}
				};
			});
			this._submit(aRequests, sPrinter);
		},

		/** Sends one request per product sequentially (one JSON payload per product). */
		_submit: function (aRequests, sPrinter) {
			var oModel = this._oViewModel;
			var aResults = [];
			oModel.setProperty("/printing", true); // prevents repeated clicks
			oModel.setProperty("/busy", true);

			return aRequests.reduce(function (pChain, oRequest) {
				return pChain.then(function () {
					return this._oService.submitPrint(oRequest.params).then(function (oEntry) {
						aResults.push(Object.assign({ request: oRequest, retryable: oEntry.Status === "Failed" }, oEntry));
						if (oEntry.Status === "Failed") {
							oRequest.product.hasError = true;
							this._addMessage("Error", oEntry.Message + " (" + this._text("colRequestId") + " " + oEntry.RequestId + ")");
						}
					}.bind(this), function (oError) {
						oRequest.product.hasError = true;
						this._addMessage("Error", oError.message);
						aResults.push({
							request: oRequest, retryable: false, Status: "Error", RequestId: "", CorrelationId: "",
							Message: oError.message, Delivery: oRequest.params.Delivery, Material: oRequest.params.Material,
							LabelQuantity: oRequest.params.LabelQuantity, PrinterName: oRequest.params.PrinterName, Payload: ""
						});
					}.bind(this));
				}.bind(this));
			}.bind(this), Promise.resolve()).then(function () {
				oModel.setProperty("/printing", false);
				oModel.setProperty("/busy", false);
				oModel.refresh(true);
				this._showResults(aResults, sPrinter);
			}.bind(this));
		},

		_showResults: function (aResults, sPrinter) {
			var iOk = aResults.filter(function (r) { return r.Status === "Completed" || r.Status === "Accepted"; }).length;
			var iLabels = aResults.reduce(function (n, r) { return n + (r.LabelQuantity || 0); }, 0);
			this._oResultModel.setData({
				results: aResults,
				summary: this._text("summary", [aResults.length, iLabels, sPrinter]) + " | " + this._text("msgPrintDone", [iOk, aResults.length]),
				failedCount: aResults.filter(function (r) { return r.retryable; }).length
			});
			this._oViewModel.setProperty("/statusText", this._text("msgPrintDone", [iOk, aResults.length]));
			this._openResultDialog();
		},

		_openResultDialog: function () {
			if (!this._pResultDialog) {
				this._pResultDialog = Fragment.load({
					id: this.getView().getId(),
					name: "zexplbl.view.PrintResult",
					controller: this
				}).then(function (oDialog) {
					this.getView().addDependent(oDialog);
					return oDialog;
				}.bind(this));
			}
			this._pResultDialog.then(function (oDialog) { oDialog.open(); });
		},

		/** Controlled retry: re-sends failed (logged) requests referencing the original RequestID. */
		onRetryFailed: function () {
			var aFailed = this._oResultModel.getProperty("/results").filter(function (r) { return r.retryable; });
			var aRequests = aFailed.map(function (r) {
				return {
					product: r.request.product,
					params: Object.assign({}, r.request.params, { ParentRequestId: r.RequestId })
				};
			});
			this.byId("printResultDialog").close();
			aRequests.forEach(function (r) { r.product.hasError = false; });
			this._clearMessages();
			this._submit(aRequests, aRequests.length ? aRequests[0].params.PrinterName : "");
		},

		onShowPayload: function (oEvent) {
			var oEntry = oEvent.getSource().getBindingContext("result").getObject();
			var oDialog = new Dialog({
				title: this._text("payloadTitle", [oEntry.RequestId]),
				contentWidth: "40rem",
				contentHeight: "30rem",
				resizable: true,
				// setText() instead of constructor settings: a JSON string would be parsed as binding syntax.
				content: new Text().setText(oEntry.Payload).addStyleClass("zexplblPayload sapUiSmallMargin"),
				endButton: new Button({
					text: this._text("close"),
					press: function () { oDialog.close(); }
				}),
				afterClose: function () { oDialog.destroy(); }
			});
			this.getView().addDependent(oDialog);
			oDialog.open();
		},

		onCloseResult: function () {
			this.byId("printResultDialog").close();
		},

		/* =========================================================== */
		/* Messages / status                                           */
		/* =========================================================== */

		_addMessage: function (sType, sText) {
			var aItems = this._oMsgModel.getProperty("/items").concat([{ type: sType, title: sText }]);
			this._oMsgModel.setProperty("/items", aItems);
			var bError = aItems.some(function (m) { return m.type === "Error"; });
			this._oViewModel.setProperty("/messageButtonType", bError ? "Negative" : "Critical");
		},

		_clearMessages: function () {
			this._oMsgModel.setProperty("/items", []);
			this._oViewModel.setProperty("/messageButtonType", "Default");
		},

		onMessagePopover: function () {
			if (!this._oMessagePopover) {
				this._oMessagePopover = new MessagePopover({
					items: {
						path: "msg>/items",
						template: new MessageItem({ type: "{msg>type}", title: "{msg>title}" })
					}
				});
				this.getView().addDependent(this._oMessagePopover);
			}
			var oButton = this.byId("messageButton");
			// The button becomes visible only after the model update has rendered.
			setTimeout(function () {
				if (oButton.getDomRef()) {
					this._oMessagePopover.openBy(oButton);
				}
			}.bind(this), 0);
		},

		_updateStatus: function () {
			var aProducts = TreeBuilder.products(this._oViewModel.getProperty("/tree/nodes"));
			var aSelected = aProducts.filter(function (p) { return p.Print; });
			var iQty = aSelected.reduce(function (n, p) {
				return n + (Validator.isPositiveWholeNumber(p.LabelQuantity) ? parseInt(p.LabelQuantity, 10) : 0);
			}, 0);
			this._oViewModel.setProperty("/selectedCount", aSelected.length);
			this._oViewModel.setProperty("/allPrintSelected", aProducts.length > 0 && aSelected.length === aProducts.length);
			this._oViewModel.setProperty("/statusText", this._text("productsSelected", [aSelected.length, iQty]));
		}
	});
});

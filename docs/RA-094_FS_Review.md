# RA-094 Functional Spec Review: Gaps, Conflicts and Open Questions

**Document reviewed:** RA-094 – EWM USDA Stamp and Bilingual Label Printing, FS v1.0 (11/16/2026)
**Purpose:** issues to resolve with the business and functional owners before the FS is approved and the build is final.
For each item, the "Build assumption" column shows what the delivered code does today, so the impact of a different decision is visible.

Severity:
- **High:** blocks build or changes the data contract.
- **Medium:** changes behavior.
- **Low:** wording or template.

## A. Conflicts inside the FS

| # | Sev | FS reference | Issue | Build assumption / recommendation |
|---|-----|--------------|-------|-----------------------------------|
| A1 | High | §2, §10 vs §7, §12.11, §12.10, §12.15, test 02 | **Where is Z006 maintained?** §2 and §10 say the user edits the Certificate Number in *Maintain Outbound Deliveries* through **Edit Delivery**. Other sections assume in-app editing: §7 needs "change delivery header text Z006" authorization, §12.11 covers "If Z006 save fails, retain the user's text… Unsaved/Error", §12.10 says "combining Z006 maintenance", and test 02 is "Edit Certificate Number to MPQ-123456 and save". | Built as **jump-out only**: the app displays Z006 and never writes it. Remove the in-app edit wording from §7, §12.10, §12.11 and test 02, or approve in-app editing as a scope change (EWM delivery text update API plus locking). |
| A2 | High | §12.4 Printer Options | **"USDA Stamp Printer" appears twice.** Item 4 reads ZPTYPE = "02", so it is the **Bilingual** printer. Code 02 is also called "Multilingual Label" here and "Bilingual" everywhere else. | Item 4 treated as the Bilingual printer (ZPTYPE 02). Rename the heading and agree on one label name. |
| A3 | High | §12.3, §12.4 "Plant", Z table | **Plant and warehouse are mixed up.** The "Plant" dropdown lists **LGNUM from /SCWM/T300**, and the Z table key ZLGNUM is a *warehouse number*. Yet the plant drives ship-from data, the **factory calendar** (T001W-FABKL is per plant) and the establishment number. §5 mentions a "warehouse-to-plant configuration" but never names it. | The footer "Plant" holds a **warehouse number**, which matches the Z table and the 1710 = 1710 example. Added mapping table **ZEXPLBL_WHPL** (LGNUM → WERKS) for the calendar; without an entry it falls back to WERKS = LGNUM. Confirm the approach, or use a standard mapping. |
| A4 | High | §12.4 "Custom Z Table" vs "Plant and printer determination" | **Printer table structure is defined twice, differently.** One version has three fields (ZLGNUM, ZPTYPE, ZPRNTN). The other "recommends" Plant / Label Action / Printer Name plus **active/date-valid** entries and a **single default** ("multiple defaults produce a configuration error"). The three-field version has no default flag. | Built with the three FS fields plus **IS_DEFAULT**. Active and date validity are **not** built. Decide whether they are needed. |
| A5 | High | §12.4 "JSON request envelope", "Minimum request envelope", "Fields for JSON File" | **Three different JSON field lists.** (1) The highlighted envelope list. (2) The "minimum request envelope", which adds TransportationUnit, Product, ProductDescription, ShipToCountry, CertificateTextZ006, Oldest/NewestProductionDate and Quantity. (3) The "Fields for JSON File" list, with a single Batch Number, Slaughter Date, Ship-from Building, Street 2 and so on. Names differ (Oldest vs Earliest, Quantity vs LabelQuantity). | Built as the **envelope** from (1) plus TransportationUnit, with the **action-specific body** from the USDA and Bilingual tables (`usdaLabel` / `bilingualLabel` objects). The Integration Suite and BarTender teams must confirm **one** contract. A sample of each payload is in the Technical Spec, section 7. |
| A6 | Medium | §12.4 "Label Quantity" vs §2, §5, §12.4 "Quantity" | **Label QTY rule.** The data-retrieval step counts *all* `Et_hu_headers` where LETYP ≠ Z001/Z003, which is per delivery, not per product, and not lowest-level only. The rest of the FS says "count of qualifying **lowest-level** nested HUs **containing the product**". Mixed-product and partial HUs are explicitly open. | Built as lowest-level HUs (BOTTOM flag) of the delivery that contain the product, LETYP ≠ Z001/Z003. A mixed-product HU counts once **for each** product it contains. Confirm. |
| A7 | Medium | §12.4 "Production Dates" vs "Production dates" bullets | **Source of production dates.** The steps read MCH1 for the batches on the **delivery items** (including batch-split children). The bullets say "qualifying stock/batches in the **nested HU hierarchy**" and exclude deleted, empty or non-relevant HUs. These can differ. | Built from the delivery-item batches (parent plus batch-split children), as the step-by-step logic says. Confirm. |
| A8 | Medium | §12.3 field table vs §12.4 selection | **The TU field points at two different identifiers.** The field table maps TU to `Et_headers – Transport – TRANSMEANS_ID` (means-of-transport ID, such as a trailer plate). The selection logic uses `/SCWM/TU_DLV-TU_NUM` (TU number). | Built on **TU_NUM**. Confirm which identifier users type or scan. |
| A9 | Medium | Search logic vs "Shipping Information" | **Two ship-to sources.** Search and display use the delivery partner (/SCDL/DB_BPLOC → BUT020 → ADRC). The payload uses the **sales order** SH partner (BAPISDORDER_GETDETAILEDLIST) and then BAPI_BUPA_*. If the ship-to was changed on the delivery, the label disagrees with the screen. | Built with the **delivery** ship-to partner for both, and BAPI_BUPA_ADDRESS/CENTRAL_GETDETAIL for the payload address. The sales order read is skipped. Confirm. |
| A10 | Medium | "Fields for JSON File" vs payload tables | **Slaughter date.** One "Slaughter Date" (HSDAT − 1 working day) is listed for the JSON. The Bilingual table has *earliest and latest* "minus 1 working day" dates, and the USDA table has no slaughter date at all. | Built with both minus-one dates in the **Bilingual** payload only. Confirm whether USDA needs one. |
| A11 | Medium | §12.3 vs §12.4 | **Goods-issue date** is "planned **or actual**" in the field table but planned only (TST_CATEGORY = PLAN) in the logic. TSTFR is a **UTC timestamp**, and the time zone for the date comparison is not defined. | Built as planned GI, compared in UTC. Recommend the warehouse time zone. |
| A12 | Low | "Fields for JSON File" | A single "Batch Number" vs a `batches` array. The typo "Earlier Expiration Date". The mockup uses "Oldest/Newest", the payload uses "Earliest/Latest". | Batches sent as a sorted, de-duplicated array. |

## B. Items missing or undefined

| # | Sev | FS reference | Gap | Needed |
|---|-----|--------------|-----|--------|
| B1 | High | §4 (highlighted) | "**A custom table to determine label number is required**", but the table is not defined anywhere, and no label number appears in any payload. | Purpose, key, fields, numbering rule, and where the number goes in the JSON. **Not built.** |
| B2 | High | §5, §12.6 (highlighted) | **Bilingual description language and address formatting** need business confirmation. "Ship-to country … maps to an allowed label **template/language**" has no mapping table. | A country → language/template mapping, or a confirmation that BarTender handles it. Built: description in logon language; address formatted as house number + street, supplement, city, region + postal code, country. |
| B3 | High | §2, §10 | **Target of Edit Delivery** is not identified (Fiori app ID, or launchpad semantic object/action, of "Maintain Outbound Delivery Orders"). | Built as configurable in `manifest.json` (`EWMOutboundDeliveryOrder-maintain` is a placeholder). The launchpad team must provide the real intent. |
| B4 | High | §7 | **Security section is mostly empty:** 7.1 definition, systems, users and roles. The "proposed custom authorization object" is never defined. | Proposed object **ZEXPLBL_PR** (ACTVT 03/16, /SCWM/LGNU, print type). Needs security-team approval, role names and approvers. |
| B5 | Medium | §8 "Process flow" step 9, logging | **Integration pattern.** "BarTender prints and returns an acknowledgement" and the statuses Accepted/Completed suggest an **asynchronous** completion, but no callback is defined. | Built as synchronous request/response through Integration Suite (status Accepted or Completed taken from the response). An async callback would need an inbound service. |
| B6 | Medium | Logging and idempotency, §12.13 | **Request log and monitoring.** No log table, retention period or monitoring screen is specified ("support monitoring by Request ID and correlation ID"). The "Submitted" and "Retried" statuses are never reached in the described flow. | Built: log table ZEXPLBL_LOG, readable through the `PrintRequest` OData entity, plus an application log for failures. A Fiori elements list on PrintRequest would cover monitoring if needed. Define retention. |
| B7 | Medium | §12.6 | "Delivery is not deleted, reversed, or in a **prohibited status**": the prohibited statuses are not listed. | List of status types and values (for example, goods issue already posted?). **Not built** beyond what the delivery query returns. |
| B8 | Medium | §12.8 | "Require TU, delivery, or warehouse plus restricted **status**/date criteria", but no status filter is on the selection screen. | Built: warehouse is required, plus a TU, a delivery or a GI date range. |
| B9 | Low | §12.7 | **Value help** for TU and delivery is required, but no source is given. Ship-To search "by name" has no source either. | Built: TU and delivery take multiple values, scanner input and paste (no value-help dialog). Ship-To accepts a number (exact) or a name (contains, on ADRC-MC_NAME1). |
| B10 | Low | §12.4 "Plant" | The Plant dropdown lists **all** /SCWM/T300 warehouses, with no authorization restriction. | Recommend listing only warehouses the user is authorized for. |

## C. Template and editorial

- Section numbering is broken. "Contingency Procedures" appears unnumbered before §6 and again as §12.14. Section 11 "Source Data Archiving" is missing from the table of contents. Sub-numbering restarts at 1 under several headings.
- Template guidance text is still in the body (end of §5, end of §12.4). Unit-test guidance text is still in §13.
- Sections 7.1–7.4, 7.6, 14 Approvals, 15 Related documents and 16 Attachments are empty and need "N/A" or content. The template says "Do not remove any sections; if not used, enter 'N/A'".
- §1: "Initiation" and "Interface Run" are blank.

## Decisions needed (summary)

1. Z006: jump-out only, or in-app edit? (A1)
2. Plant vs warehouse, and the source of the warehouse-to-plant mapping. (A3)
3. Printer table: default flag and validity fields. (A4)
4. One JSON contract, signed off with the Integration Suite and BarTender teams. (A5, A10, B5)
5. Label QTY and production-date rules for mixed or partial HUs. (A6, A7)
6. The label-number table: purpose and design. (B1)
7. Bilingual language, template and address-format rules. (B2)
8. The Edit Delivery launchpad intent. (B3)
9. Authorization object and roles. (B4)

pragma Singleton
import QtQuick

// ManualDepotUI.swift › ManualDepotStore and AppModel+ManualDepot.swift (#867): depot positions kept
// by hand. A manual depot is a securities depot without a bank connection (`manual-<uuid>`); its
// positions carry an ISIN and a piece count. The price of a position is the price the connected depot
// with the same ISIN last reported – GiroCrab never asks the network for it. Without such a depot the
// price typed in stays. The sheets: ManualDepotSheets.qml.
QtObject {
    id: store

    /// AppModel.manualDepotIDs: the accounts the user keeps by hand (loaded with the accounts).
    readonly property var ids: AppModel.manualDepotIDs

    /// "Neuer Depot-Bestand …"
    property bool showNewDepot: false
    /// "Position hinzufügen …" / "Position bearbeiten …": { accountId, previousIsin, isin, name,
    /// quantity, purchaseCents, priceCents } or null.
    property var editor: null
    /// "Position löschen …": the same shape, waiting for the answer.
    property var deleting: null
    /// "Kurse übernehmen" is running.
    property bool refreshing: false
    /// Bumped by every change: the depot view reloads its positions on it.
    property int revision: 0

    function isManual(accountID) { return !!ids[accountID] }

    /// "Neuer Depot-Bestand …"
    function openNewDepot() { showNewDepot = true }

    /// Creates the empty depot and selects it.
    function createDepot(name) {
        const id = AppModel.run(() => AppModel.core("create_manual_depot", { name: name }))
        if (id === undefined) return
        AppModel.reloadAccounts(() => { AppModel.sidebarSelection = "account:" + id })
    }

    /// "Position hinzufügen …" in `accountID`; "Position bearbeiten …" when `position` is given.
    function openEditor(accountID, position) {
        editor = position
            ? { accountId: accountID, previousIsin: position.isin, isin: position.isin,
                name: position.name, quantity: position.quantity,
                // 0 is "unknown", as everywhere in the depot tables
                purchaseCents: position.purchase_price_cents > 0 ? position.purchase_price_cents : null,
                priceCents: position.current_price_cents > 0 ? position.current_price_cents : null }
            : { accountId: accountID, previousIsin: null, isin: "", name: "", quantity: null,
                purchaseCents: null, priceCents: null }
    }

    /// "Kurse übernehmen": the last EUR price of every connected depot with the same ISIN.
    function refreshPrices() {
        if (!AppModel.isUnlocked || refreshing) return
        refreshing = true
        AppModel.coreAsync("refresh_manual_prices", {}, updated => {
            store.refreshing = false
            if (!AppModel.isUnlocked) return
            store.changed()
            AppModel.toast = updated > 0
                ? qsTr("Kurse übernommen (%1)").arg(updated)
                : qsTr("Kein Depot dieses Tresors hat diese Wertpapiere.")
        }, err => {
            store.refreshing = false
            AppModel.toast = AppModel.parseCoreError(err).message
        })
    }

    /// A position was added, changed or removed: everything that shows its value reloads.
    function changed() {
        revision++
        AppModel.reloadAccounts()
        AppModel.reloadHistory()
    }

    /// Saves the editor's form; returns false and leaves the sheet open on a core error.
    function savePosition(request, errorOut) {
        try {
            AppModel.core("save_manual_position", {
                account_id: request.accountId,
                previous_isin: request.previousIsin,
                isin: request.isin,
                name: request.name,
                quantity: request.quantity,
                purchase_price_cents: request.purchaseCents,
                price_cents: request.priceCents,
            })
        } catch (e) {
            errorOut.message = AppModel.parseCoreError(e.message).message
            return false
        }
        changed()
        return true
    }

    function openDelete(accountID, position) {
        deleting = { accountId: accountID, isin: position.isin, name: position.name }
    }

    function deletePosition(request) {
        if (AppModel.run(() => {
            AppModel.core("delete_manual_position", { account_id: request.accountId, isin: request.isin })
            return true
        }) === undefined) return
        changed()
    }
}

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// ManualDepotUI.swift › ManualDepotSheetsModifier (#867): "Neuer Depot-Bestand …", the position sheet
// and the question of "Position löschen …", driven by the ManualDepot store. Nothing here fetches a
// price: a position is valued by the connected depot that reports the same ISIN.
Item {
    // "Neuer Depot-Bestand …": a name, then an empty depot
    Sheet {
        id: newDepot
        sheetWidth: 420
        visible: ManualDepot.showNewDepot
        onAboutToShow: {
            depotNameField.text = ""
            Qt.callLater(() => depotNameField.forceActiveFocus())
        }
        onClosed: ManualDepot.showNewDepot = false
        ColumnLayout {
            width: newDepot.availableWidth
            spacing: 14
            Text { text: qsTr("Neuer Depot-Bestand"); font.pixelSize: Theme.title3; font.weight: Font.Bold; color: Theme.text
                   Accessible.role: Accessible.Heading }
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Text { text: qsTr("Name"); font.pixelSize: Theme.body; color: Theme.text }
                TextField { id: depotNameField; Layout.fillWidth: true; placeholderText: qsTr("z. B. Depot im Ausland")
                            onAccepted: newDepot.create(); Sensitive {} }
            }
            Text { text: qsTr("Ein Depot ohne Bankzugang. Die Stückzahl tragen Sie ein; den Kurs nimmt GiroCrab aus dem Depot, das dieselbe ISIN hat.")
                   font.pixelSize: Theme.caption; color: Theme.secondary; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                Button { text: qsTr("Abbrechen"); onClicked: newDepot.close() }
                Button { text: qsTr("Anlegen"); highlighted: true; onClicked: newDepot.create() }
            }
        }
        function create() {
            const name = depotNameField.text
            close()
            ManualDepot.createDepot(name)
        }
    }

    // ManualPositionSheet: add or change one position
    Sheet {
        id: posSheet
        sheetWidth: 460
        readonly property var request: ManualDepot.editor
        visible: request !== null
        /// The quantity as prefilled: while unchanged the stored, unrounded quantity is saved.
        property string prefilledQuantity: ""
        property string saveError: ""
        onAboutToShow: {
            const r = ManualDepot.editor
            if (!r) return
            isinField.text = r.previousIsin || ""
            nameField.text = r.name || ""
            quantityField.text = r.quantity > 0 ? NumberText.format(r.quantity, 8) : ""
            prefilledQuantity = quantityField.text
            purchaseField.text = r.purchaseCents !== null && r.purchaseCents !== undefined ? Fmt.plain(r.purchaseCents) : ""
            priceField.text = r.priceCents !== null && r.priceCents !== undefined ? Fmt.plain(r.priceCents) : ""
            saveError = ""
            Qt.callLater(() => isinField.forceActiveFocus())
        }
        onClosed: ManualDepot.editor = null
        /// "" = nothing entered, undefined = not a valid amount, otherwise the cents.
        readonly property var purchaseCents: purchaseField.text.trim() === "" ? null : Fmt.parseCents(purchaseField.text)
        readonly property var priceCents: priceField.text.trim() === "" ? null : Fmt.parseCents(priceField.text)
        readonly property var quantity: {
            if (request && request.quantity > 0 && quantityField.text === prefilledQuantity) return request.quantity
            const q = NumberText.parseNumber(quantityField.text)
            return q !== null && q > 0 ? q : null
        }
        readonly property bool valid: isinField.text.trim() !== "" && quantity !== null
            && purchaseCents !== undefined && priceCents !== undefined && purchaseCents >= 0 && priceCents >= 0
        readonly property bool quantityMissing: quantityField.text !== "" && quantity === null
        readonly property bool amountInvalid: (purchaseCents === undefined || priceCents === undefined
            || purchaseCents < 0 || priceCents < 0)
        function save() {
            if (!valid || !request) return
            const r = { accountId: request.accountId, previousIsin: request.previousIsin,
                        isin: isinField.text.trim(), name: nameField.text, quantity: quantity,
                        purchaseCents: purchaseCents, priceCents: priceCents }
            const errors = { message: "" }
            if (!ManualDepot.savePosition(r, errors)) { saveError = errors.message; return }
            close()
        }
        ColumnLayout {
            width: posSheet.availableWidth
            spacing: 14
            Text { text: posSheet.request && posSheet.request.previousIsin ? qsTr("Position bearbeiten") : qsTr("Position hinzufügen")
                   font.pixelSize: Theme.title3; font.weight: Font.Bold; color: Theme.text; Accessible.role: Accessible.Heading }
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 12; rowSpacing: 8
                Text { text: qsTr("ISIN"); font.pixelSize: Theme.body; color: Theme.text; Layout.alignment: Qt.AlignRight }
                TextField { id: isinField; Layout.fillWidth: true; placeholderText: qsTr("z. B. IE00BK5BQT80")
                            onAccepted: posSheet.save(); Sensitive { labels: true } }
                Text { text: qsTr("Name"); font.pixelSize: Theme.body; color: Theme.text; Layout.alignment: Qt.AlignRight }
                TextField { id: nameField; Layout.fillWidth: true; placeholderText: qsTr("optional, sonst aus dem Depot")
                            onAccepted: posSheet.save(); Sensitive {} }
                Text { text: qsTr("Stückzahl"); font.pixelSize: Theme.body; color: Theme.text; Layout.alignment: Qt.AlignRight }
                TextField { id: quantityField; Layout.fillWidth: true; placeholderText: qsTr("z. B. 12")
                            font.features: { "tnum": 1 }; onAccepted: posSheet.save(); Sensitive { amounts: true } }
                Text { text: qsTr("Einstandskurs pro Stück (EUR, optional)"); font.pixelSize: Theme.body; color: Theme.text; Layout.alignment: Qt.AlignRight }
                TextField { id: purchaseField; Layout.fillWidth: true; placeholderText: qsTr("z. B. 150,00")
                            horizontalAlignment: TextInput.AlignRight; font.features: { "tnum": 1 }
                            onAccepted: posSheet.save(); Sensitive { amounts: true } }
                Text { text: qsTr("Kurs pro Stück (EUR, nur ohne Depot mit dieser ISIN)"); font.pixelSize: Theme.body; color: Theme.text; Layout.alignment: Qt.AlignRight }
                TextField { id: priceField; Layout.fillWidth: true; placeholderText: qsTr("z. B. 167,96")
                            horizontalAlignment: TextInput.AlignRight; font.features: { "tnum": 1 }
                            onAccepted: posSheet.save(); Sensitive { amounts: true } }
            }
            Text { visible: posSheet.quantityMissing; text: qsTr("Bitte eine Stückzahl größer als 0 eingeben.")
                   font.pixelSize: Theme.caption; color: Theme.negative; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            Text { visible: posSheet.amountInvalid; text: qsTr("Bitte einen Betrag von 0 oder mehr eingeben.")
                   font.pixelSize: Theme.caption; color: Theme.negative; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            Text { text: qsTr("Hat ein verbundenes Depot diese ISIN, ersetzt dessen EUR-Kurs die eigene Eingabe.")
                   font.pixelSize: Theme.caption; color: Theme.secondary; wrapMode: Text.WordWrap; Layout.fillWidth: true }
            Text { visible: posSheet.saveError !== ""; text: posSheet.saveError; font.pixelSize: Theme.caption; color: Theme.negative
                   wrapMode: Text.WordWrap; Layout.fillWidth: true; Sensitive { labels: true } }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                Button { text: qsTr("Abbrechen"); onClicked: posSheet.close() }
                Button { text: qsTr("Speichern"); highlighted: true; enabled: posSheet.valid; onClicked: posSheet.save() }
            }
        }
    }

    // .alert("Position löschen?")
    ConfirmDialog {
        visible: ManualDepot.deleting !== null
        heading: qsTr("Position löschen?")
        message: qsTr("Die Position wird aus dem Depot entfernt.")
        actionTitle: qsTr("Löschen")
        property var position: null
        onAboutToShow: position = ManualDepot.deleting
        onConfirmed: { const p = position; position = null; if (p) ManualDepot.deletePosition(p) }
        onClosed: ManualDepot.deleting = null
    }
}

import SwiftUI

/// Bill (Phase 4): catalog search -> cart with quantities ->
/// checkout with cash / online / khata split legs -> receipt.
/// Catalog add/edit/stock lives here too (Catalog button).
struct BillView: View {
    @EnvironmentObject var store: ShopStore
    @State private var query = ""
    @State private var lines: [CartLine] = []
    @State private var showCheckout = false
    @State private var showCatalog = false
    @State private var showManual = false
    @State private var receiptOutcome: ShopStore.CheckoutOutcome?
    @State private var showScanner = false
    @State private var category = "ALL"
    @State private var stockFilter = "all"
    @State private var selectionMode = false
    @State private var selectedKeys: Set<String> = []
    @State private var showBulk = false
    @State private var deleting: ProductRow?
    @State private var limit = 100
    private var categories: [String] { store.productCategories }
    private var searchResults: [ProductRow] {
        CatalogCore.search(store.shownProducts, query: query)
            .filter { category == "ALL" || $0.category == category }
    }
    private var shown: [ProductRow] {
        Array(searchResults.prefix(80))
    }
    private var cartTotal: Double { PosCore.subtotal(lines) }
    private var cartCount: Int { lines.reduce(0) { $0 + $1.qty } }

    var body: some View {
        ZStack(alignment: .bottom) {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Mobile POS & Billing")
                    HStack(spacing: 6) {
                        Circle().fill(Graphite.success).frame(width: 7, height: 7)
                        Text("Synced").font(Graphite.body(12))
                            .foregroundColor(Graphite.slate)
                        Spacer()
                        Button { showCatalog = true } label: {
                            Label("Catalog", systemImage: "list.bullet")
                                .font(Graphite.body(12).bold())
                                .foregroundColor(Graphite.platinum)
                        }.buttonStyle(.plain)
                        Button { showManual = true } label: {
                            Label("General", systemImage: "plus")
                                .font(Graphite.body(12).bold())
                                .foregroundColor(Graphite.platinum)
                        }.buttonStyle(.plain)
                    }
                    ReadOnlyNote()
                    PendingSection()
                    HStack(spacing: 10) {
                        SearchField(placeholder: "Search products by name or barcode",
                                    text: $query)
                        Button { showScanner = true } label: {
                            Label("Scan barcode", systemImage: "barcode.viewfinder")
                                .labelStyle(.iconOnly)
                                .accessibilityLabel("Scan barcode with camera")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.black)
                                .frame(width: 46, height: 46)
                                .background(Graphite.platinum).clipShape(Circle())
                        }.buttonStyle(.plain)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.self) { cat in
                                FilterChip(title: cat, selected: category == cat) {
                                    category = cat
                                }
                            }
                        }.padding(.vertical, 2)
                    }
                    if !lines.isEmpty { cartSection }
                    if store.loading && store.products.isEmpty {
                        Text("Loading catalog…").foregroundColor(Graphite.slate)
                    } else if shown.isEmpty {
                        Text("No item matches. Add it from Catalog, or use General item.")
                            .foregroundColor(Graphite.slate)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)],
                              spacing: 10) {
                        ForEach(shown, id: \.key) { product in
                            productCard(product)
                        }
                    }
                    if searchResults.count > shown.count {
                        Text("Showing first \(shown.count) — search to narrow.")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Color.clear.frame(height: 170)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
            checkoutBar
        }
        .sheet(isPresented: $showCheckout) {
            CheckoutView(lines: lines) { outcome in
                receiptOutcome = outcome
                lines = []
                showCheckout = false
            }
            .environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showCatalog) {
            CatalogView().environmentObject(store).graphiteSheet()
        }
                .sheet(isPresented: $showScanner) {
            VStack(spacing: 12) {
                Text("Scan barcode").font(.headline)
                Text("Point camera at barcode. Item adds to cart; unknown barcode goes to search.")
                    .font(.subheadline).foregroundColor(.gray)
                BarcodeScannerView { code in
                    showScanner = false
                    if let product = store.shownProducts.first(where: { $0.barcode == code }) {
                        add(product)
                    } else { query = code }
                }
                Button("Cancel scanning") { showScanner = false }.bold()
            }.padding()
        }
        .sheet(isPresented: $showManual) {
            ManualItemView { line in lines.append(line) }
        }
        .sheet(item: Binding(
            get: { receiptOutcome.map { SheetKey(id: $0.receipt.saleId) } },
            set: { if $0 == nil { receiptOutcome = nil } })) { _ in
            if let receiptOutcome {
                ReceiptView(receipt: receiptOutcome.receipt,
                            landed: receiptOutcome.landed)
                    .environmentObject(store).graphiteSheet()
            }
        }
    }

    private func productCard(_ product: ProductRow) -> some View {
        let inCart = lines.first { $0.productKey == product.key }?.qty ?? 0
        return Button { add(product) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(product.name).font(.system(size: 13, weight: .bold))
                    .foregroundColor(Graphite.ink).lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                if store.isPendingProduct(product.key) { PendingChip() }
                Spacer(minLength: 8)
                Text(Money.rs(product.price))
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(Graphite.ink)
                HStack {
                    Text("Stock: \(product.stock)")
                        .font(Graphite.body(11))
                        .foregroundColor(product.stock <= 0
                                         ? Graphite.danger : Graphite.amber)
                    Spacer()
                    if inCart > 0 {
                        Text("×\(inCart)").font(Graphite.body(12).bold())
                            .foregroundColor(Graphite.success)
                    }
                    Image(systemName: "plus.circle.fill")
                        .foregroundColor(Graphite.platinum)
                        .accessibilityLabel("Add \(product.name)")
                }
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 118,
                                alignment: .leading)
            .graphiteCard(radius: 14)
        }.buttonStyle(.plain)
    }

    private func productRow(_ product: ProductRow) -> some View {
        let inCart = lines.first { $0.productKey == product.key }?.qty ?? 0
        return Button { add(product) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(product.name).font(.headline)
                            .foregroundColor(Graphite.ink)
                        if store.isPendingProduct(product.key) {
                            PendingChip()
                        }
                    }
                    Text("\(product.category) · stock \(product.stock)"
                         + (product.barcode.isEmpty
                            ? "" : " · \(product.barcode)"))
                        .font(.caption)
                        .foregroundColor(product.stock <= 0
                                         ? Graphite.danger : Graphite.slate)
                }
                Spacer()
                if inCart > 0 {
                    Text("×\(inCart)").font(.headline.bold())
                        .foregroundColor(Graphite.success)
                }
                Text(Money.rs(product.price))
                    .font(.headline).foregroundColor(Graphite.ink)
                Label("Add", systemImage: "plus.circle.fill").font(.caption.bold())
                    .foregroundColor(Graphite.success)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard()
        }
        .buttonStyle(.plain)
    }

    private func add(_ product: ProductRow) {
        let current = lines.first {
            $0.productKey == product.key }?.qty ?? 0
        guard product.stock <= 0 || current < product.stock else {
            store.show("Only \(product.stock) in stock for \(product.name).")
            return
        }
        if let index = lines.firstIndex(
            where: { $0.productKey == product.key }) {
            lines[index].qty += 1
        } else {
            lines.append(CartLine(product: product))
        }
    }

    private var cartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CART").font(.caption.bold()).tracking(1.5)
                    .foregroundColor(Graphite.slate)
                Spacer()
                Button("Clear") { lines = [] }
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.danger)
            }
            ForEach(lines) { line in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name).font(.subheadline.bold())
                            .foregroundColor(Graphite.ink)
                        Text("\(Money.rs(line.price)) each")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    qtyButton("minus", "Less") { changeQty(line, delta: -1) }
                    Text("\(line.qty)").font(.headline)
                        .foregroundColor(Graphite.ink)
                        .frame(minWidth: 28)
                    qtyButton("plus", "More") { changeQty(line, delta: 1) }
                    Text(Money.rs(line.total))
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.ink)
                        .frame(minWidth: 76, alignment: .trailing)
                }
                .padding(12)
                .graphiteCard()
            }
        }
    }

    private func qtyButton(_ icon: String, _ label: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).labelStyle(.iconOnly)
                .accessibilityLabel(label)
                .font(.subheadline.bold())
                .foregroundColor(Graphite.success)
                .frame(width: 34, height: 34)
                .background(Graphite.cardStart)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func changeQty(_ line: CartLine, delta: Int) {
        guard let index = lines.firstIndex(
            where: { $0.productKey == line.productKey }) else { return }
        if delta > 0,
           let product = store.shownProducts.first(
               where: { $0.key == line.productKey }),
           product.stock > 0, lines[index].qty >= product.stock {
            store.show("Only \(product.stock) in stock for \(product.name).")
            return
        }
        lines[index].qty += delta
        if lines[index].qty <= 0 { lines.remove(at: index) }
    }

    private var checkoutBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(cartCount) Items in Cart")
                    .font(.caption).foregroundColor(Graphite.slate)
                Text(Money.rs(cartTotal)).font(.title3.bold())
                    .foregroundColor(Graphite.ink)
            }
            Spacer()
            Button {
                showCheckout = true
            } label: {
                Label("Checkout", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .padding(.horizontal, 20).padding(.vertical, 13)
                    .background(lines.isEmpty ? Graphite.slate.opacity(0.45)
                                : Graphite.platinum)
                    .foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain).disabled(lines.isEmpty)
        }
        .padding(12)
        .frostedSurface(radius: 16)
        .padding(.horizontal, 14)
        .padding(.bottom, 74)
    }
}

/// General (non-catalog) item: productId 0, no stock move, exactly
/// the batch-paste general-items shape.
struct ManualItemView: View {
    @Environment(\.dismiss) var dismiss
    var onAdd: (CartLine) -> Void
    @State private var name = "General items"
    @State private var priceText = ""
    @State private var qtyText = "1"

    var body: some View {
        ZStack {
            AsciiBackground()
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader(title: "General item",
                             subtitle: "Not in catalog — no stock moves.")
                NoteField(label: "Item name", text: $name)
                AmountField(label: "Price (Rs.)", text: $priceText)
                AmountField(label: "Quantity", text: $qtyText)
                PrimaryButton(
                    title: "Add to bill",
                    disabled: (Double(priceText) ?? 0) <= 0) {
                    let ms = Int64(Date().timeIntervalSince1970 * 1000)
                    onAdd(CartLine(
                        productKey: "manual_\(ms)", productId: 0,
                        name: name.trimmingCharacters(in: .whitespaces)
                            .isEmpty ? "General items" : name,
                        barcode: "", category: "General",
                        price: Double(priceText) ?? 0,
                        qty: max(1, Int(qtyText) ?? 1)))
                    dismiss()
                }
                Spacer()
            }
            .padding(16)
        }
    }
}

/// Checkout: discount, cash/online/khata split legs (must add to
/// the bill), customer pick for khata (existing or quick name),
/// tendered/change for the cash leg.
struct CheckoutView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var lines: [CartLine]
    var onDone: (ShopStore.CheckoutOutcome) -> Void

    @State private var discountText = ""
    @State private var cashText = ""
    @State private var onlineText = ""
    @State private var khataText = ""
    @State private var onlineMethod: String? = "EasyPaisa"
    @State private var tenderedText = ""
    @State private var customerQuery = ""
    @State private var pickedCustomerKey: String?
    @State private var quickName = ""
    @State private var saving = false
    @State private var seeded = false

    private var subtotal: Double { PosCore.subtotal(lines) }
    private var discount: Double { Double(discountText) ?? 0 }
    private var billTotal: Double {
        PosCore.total(subtotal: subtotal, discount: discount)
    }
    private var cash: Double { Double(cashText) ?? 0 }
    private var online: Double { Double(onlineText) ?? 0 }
    private var khata: Double { Double(khataText) ?? 0 }
    private var legsSum: Double { cash + online + khata }
    private var remaining: Double { billTotal - legsSum }
    private var pickedCustomer: KhataPerson? {
        pickedCustomerKey.flatMap { store.person(key: $0) }
    }
    private var customerMatches: [KhataPerson] {
        let q = customerQuery.lowercased()
        let all = q.isEmpty ? store.people : store.people.filter {
            $0.name.lowercased().contains(q)
        }
        return Array(all.prefix(8))
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Checkout",
                                 subtitle: "Legs must add up to the bill.")
                    ReadOnlyNote()
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(lines) { line in
                            HStack {
                                Text("\(line.qty)x \(line.name)")
                                    .foregroundColor(Graphite.ink)
                                Spacer()
                                Text(Money.rs(line.total))
                                    .foregroundColor(Graphite.ink)
                            }
                            .font(.subheadline)
                        }
                        Divider().background(Color.white.opacity(0.12))
                        HStack {
                            Text("Subtotal").foregroundColor(Graphite.slate)
                            Spacer()
                            Text(Money.rs(subtotal))
                                .foregroundColor(Graphite.ink)
                        }
                        .font(.subheadline)
                    }
                    .padding(14).graphiteCard()
                    AmountField(label: "Discount (Rs., optional)",
                                text: $discountText)
                    HStack {
                        Text("Bill total").font(.headline)
                            .foregroundColor(Graphite.ink)
                        Spacer()
                        Text(Money.rs(billTotal)).font(.title3.bold())
                            .foregroundColor(Graphite.success)
                    }
                    .padding(14).graphiteCard()
                    HStack(spacing: 8) {
                        quickFill("All cash") {
                            cashText = plain(billTotal)
                            onlineText = ""; khataText = ""
                        }
                        quickFill("All online") {
                            onlineText = plain(billTotal)
                            cashText = ""; khataText = ""
                        }
                        quickFill("All khata") {
                            khataText = plain(billTotal)
                            cashText = ""; onlineText = ""
                        }
                    }
                    AmountField(label: "Cash leg (Rs.)", text: $cashText)
                    AmountField(label: "Online leg (Rs.)", text: $onlineText)
                    if online > 0 {
                        ChoiceRow(
                            label: "Online method",
                            options: PosCore.onlineMethods.map {
                                (value: $0, title: $0)
                            },
                            selection: $onlineMethod)
                    }
                    AmountField(label: "Khata leg — udhaar (Rs.)",
                                text: $khataText)
                    Text(abs(remaining) < 0.005
                         ? "Legs add up to the bill."
                         : remaining > 0
                            ? "\(Money.rs(remaining)) still to assign to a leg."
                            : "Legs are \(Money.rs(-remaining)) over the bill.")
                        .font(.subheadline.bold())
                        .foregroundColor(abs(remaining) < 0.005
                                         ? Graphite.success
                                         : Graphite.danger)
                    if cash > 0 {
                        AmountField(label: "Cash tendered (Rs.)",
                                    text: $tenderedText)
                        let tendered = Double(tenderedText) ?? cash
                        if tendered > cash {
                            Text("Change to return: \(Money.rs(tendered - cash))")
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.success)
                        }
                    }
                    if khata > 0 { customerSection }
                    PrimaryButton(
                        title: saving ? "Saving bill…" : "Save bill",
                        disabled: saving || !store.canWrite
                            || abs(remaining) >= 0.005) {
                        save()
                    }
                    Button("Back to bill") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
        .onAppear {
            if !seeded {
                seeded = true
                cashText = plain(billTotal)
                tenderedText = plain(billTotal)
            }
        }
    }

    private func plain(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value))
            : String(format: "%.2f", value)
    }

    private func quickFill(_ title: String,
                           action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.bold())
            .foregroundColor(Graphite.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 11)
            .graphiteCard()
            .buttonStyle(.plain)
    }

    private var customerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Khata customer (required)")
                .font(.subheadline.bold()).foregroundColor(Graphite.ink)
            if let pickedCustomer {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pickedCustomer.name).font(.headline)
                            .foregroundColor(Graphite.ink)
                        Text("Owes \(Money.rs(store.shownBalance(pickedCustomer))) now")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Button("Change") { pickedCustomerKey = nil }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.success)
                }
                .padding(12).graphiteCard()
            } else {
                SearchField(placeholder: "Search khata name",
                            text: $customerQuery)
                ForEach(customerMatches) { person in
                    Button { pickedCustomerKey = person.key } label: {
                        HStack {
                            Text(person.name).font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            if person.isQuick {
                                Text("Quick").font(.caption2.bold())
                                    .foregroundColor(Graphite.slate)
                            }
                            Spacer()
                            Text("owes \(Money.rs(store.shownBalance(person)))")
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                        .padding(12).graphiteCard()
                    }
                    .buttonStyle(.plain)
                }
                NoteField(label: "Or quick khata name (no customer record)",
                          text: $quickName)
            }
        }
    }

    private func save() {
        var legs: [CheckoutLeg] = []
        if cash > 0.005 { legs.append(CheckoutLeg(method: "Cash", amount: cash)) }
        if online > 0.005 {
            legs.append(CheckoutLeg(method: onlineMethod ?? "EasyPaisa",
                                    amount: online))
        }
        if khata > 0.005 {
            legs.append(CheckoutLeg(method: PosCore.khataMethod,
                                    amount: khata))
        }
        saving = true
        Task {
            let outcome = await store.checkout(
                lines: lines, discount: discount, legs: legs,
                tendered: cash > 0 ? (Double(tenderedText) ?? cash) : 0,
                customer: pickedCustomer,
                quickName: quickName.isEmpty ? nil : quickName)
            saving = false
            if let outcome { onDone(outcome) }
        }
    }
}

/// Catalog: search, add, edit (price/cost/stock/category/barcode).
struct CatalogView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var editingKey: String?
    @State private var showNew = false
    @State private var showScanner = false
    @State private var category = "ALL"
    @State private var stockFilter = "all"
    @State private var selectionMode = false
    @State private var selectedKeys: Set<String> = []
    @State private var showBulk = false
    @State private var deleting: ProductRow?
    @State private var limit = 100
    private var categories: [String] {
        ["ALL"] + Array(Set(store.shownProducts.map(\.category)
            .filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [ProductRow] {
        CatalogCore.search(store.shownProducts, query: query)
            .filter { product in
                if category != "ALL", product.category != category {
                    return false
                }
                switch stockFilter {
                case "out": return product.stock <= 0
                case "low": return product.stock > 0 && product.stock <= 5
                default: return true
                }
            }
            .sorted {
                stockFilter == "all"
                    ? $0.name.lowercased() < $1.name.lowercased()
                    : $0.stock < $1.stock
            }
    }
    private var shown: [ProductRow] { Array(filtered.prefix(limit)) }
    private var outCount: Int {
        store.shownProducts.filter { $0.stock <= 0 }.count
    }
    private var lowCount: Int {
        store.shownProducts.filter { $0.stock > 0 && $0.stock <= 5 }.count
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Catalog",
                        subtitle: "\(store.shownProducts.count) items · tap to edit price/stock")
                    ReadOnlyNote()
                    PendingSection()
                    Button { showNew = true } label: {
                        Label("Add item", systemImage: "plus")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(12)
                            .background(Graphite.platinum)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    SearchField(placeholder: "Search item, barcode, category",
                                text: $query)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Stock Alerts: \(outCount) out of stock · \(lowCount) low (5 or less)")
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.amber)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach([("all","All stock"),
                                         ("out","Out of stock"),
                                         ("low","Low stock")],
                                        id: \.0) { item in
                                    FilterChip(
                                        title: item.1,
                                        selected: stockFilter == item.0) {
                                        stockFilter = item.0
                                    }
                                }
                                ForEach(categories, id: \.self) { cat in
                                    FilterChip(
                                        title: cat,
                                        selected: category == cat) {
                                        category = cat
                                    }
                                }
                            }.padding(.vertical, 2)
                        }
                        HStack(spacing: 12) {
                            Button(selectionMode
                                   ? "Cancel selection (\(selectedKeys.count) selected)"
                                   : "Select items for bulk edit") {
                                selectionMode.toggle()
                                if !selectionMode { selectedKeys = [] }
                            }.font(.subheadline.bold())
                                .foregroundColor(Graphite.platinum)
                            if selectionMode {
                                Button("Bulk Edit") { showBulk = true }
                                    .font(.subheadline.bold())
                                    .foregroundColor(Graphite.success)
                                    .disabled(selectedKeys.isEmpty)
                            }
                        }
                        Text("Long-press an item to select it. Swipe left to delete.")
                            .font(.caption).foregroundColor(Graphite.slateDim)
                    }
                    .padding(12).graphiteCard(radius: 12)
                    Button { showScanner = true } label: {
                        Label("Scan barcode with camera", systemImage: "barcode.viewfinder")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(12)
                            .graphiteCard().foregroundColor(Graphite.success)
                    }
                    ForEach(shown, id: \.key) { product in
                        SwipeDeleteRow(enabled: !selectionMode,
                                       onDelete: { deleting = product }) {
                        Button {
                            if selectionMode {
                                if selectedKeys.contains(product.key) {
                                    selectedKeys.remove(product.key)
                                } else {
                                    selectedKeys.insert(product.key)
                                }
                            } else {
                                editingKey = product.key
                            }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(product.name).font(.headline)
                                            .foregroundColor(Graphite.ink)
                                        if store.isPendingProduct(product.key) {
                                            PendingChip()
                                        }
                                    }
                                    Text("\(product.category)"
                                         + (product.barcode.isEmpty
                                            ? "" : " · \(product.barcode)")
                                         + " · cost \(Money.rs(product.costPrice))")
                                        .font(.caption)
                                        .foregroundColor(Graphite.slate)
                                }
                                Spacer()
                                if selectionMode {
                                    Image(systemName: selectedKeys
                                        .contains(product.key)
                                        ? "checkmark.circle.fill"
                                        : "circle")
                                        .foregroundColor(Graphite.success)
                                }
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(Money.rs(product.price))
                                        .font(.headline)
                                        .foregroundColor(Graphite.ink)
                                    Text("stock \(product.stock)")
                                        .font(.caption.bold())
                                        .foregroundColor(
                                            product.stock <= 0
                                                ? Graphite.danger
                                                : Graphite.success)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                        }
                        .buttonStyle(.plain)
                        .onLongPressGesture {
                            selectionMode = true
                            selectedKeys.insert(product.key)
                        }
                        }
                    }
                    if filtered.count > shown.count {
                        Button("Show more items (\(filtered.count - shown.count) more)") {
                            limit += 100
                        }.font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                    }
                    Button("Done") { dismiss() }
                        .font(.headline).foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(10)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        .sheet(isPresented: $showScanner) {
            VStack(spacing: 12) {
                Text("Scan barcode").font(.headline)
                BarcodeScannerView { code in showScanner = false; query = code }
                Button("Cancel scanning") { showScanner = false }.bold()
            }.padding()
        }
        .confirmationDialog("Delete this item?",
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete item", role: .destructive) {
                if let deleting {
                    Task { _ = await store.deleteProduct(deleting) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .sheet(isPresented: $showBulk) {
            BulkEditView(keys: Array(selectedKeys)) {
                selectionMode = false
                selectedKeys = []
            }.environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showNew) {
            ProductEditView(existing: nil).environmentObject(store).graphiteSheet()
        }
        .sheet(item: Binding(
            get: { editingKey.map { SheetKey(id: $0) } },
            set: { editingKey = $0?.id })) { sheet in
            if let product = store.shownProducts.first(
                where: { $0.key == sheet.id }) {
                ProductEditView(existing: product)
                    .environmentObject(store).graphiteSheet()
            }
        }
    }
}

struct ProductEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var existing: ProductRow?
    @State private var name = ""
    @State private var barcode = ""
    @State private var priceText = ""
    @State private var costText = ""
    @State private var stockText = ""
    @State private var category = "General"
    @State private var saving = false
    @State private var seeded = false

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: existing == nil ? "Add item" : "Edit item",
                        subtitle: existing == nil
                            ? "New catalog item, saved to the same products list."
                            : "Stock here is the counted stock — saving sets it exactly.")
                    NoteField(label: "Item name", text: $name)
                    NoteField(label: "Barcode (optional)", text: $barcode)
                    AmountField(label: "Selling price (Rs.)",
                                text: $priceText)
                    AmountField(label: "Cost price (Rs.)", text: $costText)
                    AmountField(label: "Stock (pieces)", text: $stockText)
                    NoteField(label: "Category", text: $category)
                    PrimaryButton(
                        title: saving ? "Saving…" : "Save item",
                        disabled: saving || !store.canWrite
                            || name.trimmingCharacters(
                                in: .whitespaces).isEmpty) {
                        saving = true
                        Task {
                            let ok = await store.saveProduct(
                                existingKey: existing?.key, name: name,
                                barcode: barcode,
                                price: Double(priceText) ?? 0,
                                costPrice: Double(costText) ?? 0,
                                stock: Int(stockText) ?? 0,
                                category: category)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    if let existing {
                        Button("Delete item") {
                            Task { if await store.deleteProduct(existing) { dismiss() } }
                        }
                        .font(.headline).foregroundColor(Graphite.danger)
                        .frame(maxWidth: .infinity).padding(12).graphiteCard()
                    }
                    Button("Cancel") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            if let existing {
                name = existing.name
                barcode = existing.barcode
                priceText = plain(existing.price)
                costText = plain(existing.costPrice)
                stockText = String(existing.stock)
                category = existing.category
            }
        }
    }

    private func plain(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value))
            : String(format: "%.2f", value)
    }
}


struct BulkEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var keys: [String]
    var onDone: () -> Void
    @State private var priceText = ""
    @State private var costText = ""
    @State private var stockText = ""
    @State private var category = ""
    @State private var note = ""
    @State private var saving = false
    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Bulk edit · \(keys.count) items",
                        subtitle: "Only fields you type change. Empty = keep each item's own value.")
                    AmountField(label: "Selling price for all (optional)",
                                text: $priceText)
                    AmountField(label: "Cost price for all (optional)",
                                text: $costText)
                    AmountField(label: "Stock for all (optional)",
                                text: $stockText)
                    NoteField(label: "Category for all (optional)",
                              text: $category)
                    if !note.isEmpty {
                        Text(note).foregroundColor(Graphite.success)
                    }
                    PrimaryButton(
                        title: saving ? "Saving…" : "Apply bulk edit",
                        disabled: saving || !store.canWrite) {
                        saving = true
                        Task {
                            note = await store.bulkEditProducts(
                                keys: keys,
                                price: Double(priceText),
                                cost: Double(costText),
                                stock: Int(stockText),
                                category: category.isEmpty
                                    ? nil : category)
                            saving = false
                            onDone()
                        }
                    }
                    Button("Close") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                }.padding(16)
            }
        }
    }
}

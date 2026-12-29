import AppKit
import Combine
import ClipCore

/// パレットでできる操作。⌘K の一覧にも出す。
enum PaletteAction: CaseIterable, Hashable {
    case paste
    case copy
    case pastePlainText
    case pasteKeepOpen
    case filter
    case togglePin
    case edit
    case copyText
    case showInFinder
    case open
    case copyPath
    case quickLook
    case delete
    case deleteAll
}

final class PaletteModel: ObservableObject {
    enum Mode: Equatable {
        case list
        case edit
        case actions
        case filters
    }

    let store: HistoryStore
    private let settings: SettingsModel

    @Published var query = "" {
        didSet { if query != oldValue { reload(selectFirst: true) } }
    }
    @Published var filter: ClipFilter = .all {
        didSet { if filter != oldValue { reload(selectFirst: true) } }
    }
    @Published private(set) var items: [ClipEntry] = []
    @Published var selectedID: Int64?
    @Published var mode: Mode = .list
    @Published var editDraft = ""
    @Published var overlayIndex = 0
    @Published var toast: String?
    /// 値が変わるたびに検索欄へフォーカスを戻す。
    @Published var focusToken = 0

    private var toastWork: DispatchWorkItem?
    private var deleteAllArmedUntil: Date?

    init(store: HistoryStore, settings: SettingsModel) {
        self.store = store
        self.settings = settings
    }

    var defaultAction: DefaultAction { settings.value.defaultAction }

    var pinnedItems: [ClipEntry] { items.filter(\.isPinned) }
    var unpinnedItems: [ClipEntry] { items.filter { !$0.isPinned } }

    var selected: ClipEntry? {
        guard let selectedID else { return nil }
        return items.first { $0.id == selectedID }
    }

    var emptyMessage: String {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? filter.emptyMessage : "一致する項目はありません。"
    }

    // MARK: - 一覧

    func reload(selectFirst: Bool = false) {
        let previous = selectedID
        items = store.query(query, filter: filter)
        if selectFirst || previous == nil || !items.contains(where: { $0.id == previous }) {
            selectedID = items.first?.id
        }
    }

    /// 開いたときは、ピン留めの下にある最新の項目を選ぶ。
    func resetForOpen() {
        mode = .list
        toast = nil
        deleteAllArmedUntil = nil
        if !query.isEmpty { query = "" }
        if filter != .all { filter = .all }
        reload()
        selectedID = unpinnedItems.first?.id ?? items.first?.id
        focusToken += 1
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? -1
        let next = min(max(current + delta, 0), items.count - 1)
        selectedID = items[next].id
    }

    /// 見えているピン留めの n 番目（0 始まり、⌘1〜⌘9・⌘0 用）。
    func pinnedEntry(at index: Int) -> ClipEntry? {
        let pins = pinnedItems
        return index < pins.count ? pins[index] : nil
    }

    // MARK: - 操作の一覧

    func isAvailable(_ action: PaletteAction, for entry: ClipEntry?) -> Bool {
        switch action {
        case .filter:
            return true
        case .deleteAll:
            return !unpinnedItems.isEmpty
        default:
            break
        }
        guard let entry else { return false }
        switch action {
        case .edit:
            return entry.kind == .text || entry.kind == .color
        case .copyText:
            return !PasteActions.ocrURLs(for: entry, store: store).isEmpty
        case .showInFinder, .open, .copyPath, .quickLook:
            return entry.kind == .files || entry.kind == .image
        default:
            return true
        }
    }

    var availableActions: [PaletteAction] {
        PaletteAction.allCases.filter { isAvailable($0, for: selected) }
    }

    /// ↩ で行う操作。
    var primaryAction: PaletteAction {
        switch defaultAction {
        case .paste: return .paste
        case .copy: return .copy
        case .pastePlainText: return .pastePlainText
        }
    }

    /// ⌘↩ で行う操作（↩ と入れ替わる）。
    var secondaryAction: PaletteAction {
        defaultAction == .paste ? .copy : .paste
    }

    func title(for action: PaletteAction) -> String {
        switch action {
        case .paste: return "貼り付け"
        case .copy: return "クリップボードにコピー"
        case .pastePlainText: return "プレーンテキストで貼り付け"
        case .pasteKeepOpen: return "貼り付けてウィンドウを開いたままにする"
        case .filter: return "種類で絞り込む"
        case .togglePin: return selected?.isPinned == true ? "ピンを外す" : "ピン留め"
        case .edit: return "編集"
        case .copyText: return "画像のテキストをコピー"
        case .showInFinder: return "Finder で表示"
        case .open: return "開く"
        case .copyPath: return "パスをコピー"
        case .quickLook: return "Quick Look"
        case .delete: return "削除"
        case .deleteAll: return "すべて削除（ピン留めは残す）"
        }
    }

    func shortcutLabel(for action: PaletteAction) -> String {
        if action == primaryAction { return "↩" }
        if action == secondaryAction { return "⌘↩" }
        switch action {
        case .pastePlainText: return "⌃⌘↩"
        case .pasteKeepOpen: return "⌥↩"
        case .filter: return "⌘P"
        case .togglePin: return "⌘."
        case .edit: return "⌘E"
        case .copyText: return "⇧⌘T"
        case .showInFinder: return "⌘F"
        case .quickLook: return "⌘Y"
        case .delete: return "⌃X"
        case .deleteAll: return "⌃⇧X"
        default: return ""
        }
    }

    // MARK: - 重ねて出す一覧（⌘K と ⌘P）

    func openOverlay(_ mode: Mode) {
        self.mode = mode
        switch mode {
        case .filters:
            overlayIndex = ClipFilter.allCases.firstIndex(of: filter) ?? 0
        default:
            overlayIndex = 0
        }
    }

    var overlayCount: Int {
        switch mode {
        case .actions: return availableActions.count
        case .filters: return ClipFilter.allCases.count
        default: return 0
        }
    }

    func moveOverlay(_ delta: Int) {
        guard overlayCount > 0 else { return }
        overlayIndex = min(max(overlayIndex + delta, 0), overlayCount - 1)
    }

    func closeOverlay() {
        mode = .list
        focusToken += 1
    }

    // MARK: - 編集

    func beginEdit() {
        guard let entry = selected, entry.kind == .text || entry.kind == .color else { return }
        editDraft = entry.text ?? ""
        mode = .edit
    }

    func cancelEdit() {
        mode = .list
        focusToken += 1
    }

    // MARK: - すべて削除の確認

    /// 1回目は確認だけ出し、3秒以内にもう一度押したら true。
    func confirmDeleteAll() -> Bool {
        if let until = deleteAllArmedUntil, until > Date() {
            deleteAllArmedUntil = nil
            return true
        }
        deleteAllArmedUntil = Date().addingTimeInterval(3)
        showToast("もう一度 ⌃⇧X を押すと、ピン留め以外をすべて削除します")
        return false
    }

    // MARK: - お知らせ

    func showToast(_ message: String) {
        toast = message
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}

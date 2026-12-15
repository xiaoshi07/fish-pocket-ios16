import UIKit
import WebKit

/// Word、Excel、PowerPoint 文件用 iOS 自带的文档预览画成 PDF，给引擎的 `office_render` 和
/// `office_convert --format pdf` 用（`engine/plugins/office-kit-ios`）。iOS 上没有 LibreOffice，
/// 但 WebKit 认得这些格式：`loadFileURL` 打开一个 .docx，系统先把它转成网页（「文件」App 的预览
/// 也是这一套），我们再把网页按文档的样子输出成 PDF，页面怎么出图由引擎按 DSH 的规则做。
///
/// - Word：系统给的是一整条不分页的网页，页宽、左右边距和文档一致。这里按文档的纸张大小和上下
///   边距自己分页（不切断一行字，手动分页符另起一页），一页一页截下来放到纸上。不用系统的打印
///   排版：WebKit 打印时按纸宽的 1.25 倍排版再缩回纸宽，iOS 26 及以前字只剩八成大，各版本还不一样。
///   页眉页脚只在开头和结尾各出现一次，行距由系统定，分页和 Word 不完全一样。
/// - PowerPoint：每张幻灯片是一个 `div.slide`，一张一页。
/// - Excel：一张可见的工作表一个网页（多张时在 iframe 里，点上面的标签切换），隐藏的表、隐藏的
///   行列系统直接不出。每张表画出数据和图表占的区域；引擎给了出图的分辨率和像素上限时，大表按
///   上限切成几页，和 LibreOffice 把大表切块一样。要画某个区域时，引擎把 A1 区域换算成网页表格的
///   行列序号（去掉了隐藏行列）传进来。
///
/// 网页不联网（内容规则拦掉 http、https），不存任何东西（`nonPersistent`）。系统的预览在 App
/// 进后台、又没有后台保活时会停住，等不到就按超时报错，说明要回到 App 或打开后台保活。
@MainActor
final class OfficeRenderer: NSObject {
    struct Failure: Error {
        /// 引擎按它分类：`invalid-document`、`invalid-request`、`timeout`、`failed`。
        let code: String
        let message: String
    }

    enum Kind: String { case text, spreadsheet, presentation }

    /// 一张表里要画的网页表格行列，0 起，含两端，已经去掉隐藏的行列。
    struct Cells { let top, left, bottom, right: Int }

    /// 出图的分辨率和每张图的像素上限：每一页都按它画得下。
    struct Tile { let dpi: Double; let maxDimension: Int; let maxPixels: Int }

    struct Options {
        var kind: Kind
        /// Word 的纸张大小（点），引擎从 .docx 里读到的；没有时按页宽猜。
        var pageSize: CGSize?
        /// 没单独设字号的文字的字号（点），引擎从 .docx 的默认段落样式读到的。系统的网页给它们
        /// 18，是为在手机上读，不是文档的样子。
        var fontSize: Double?
        var sheet: String?
        var cells: Cells?
        var tile: Tile?
    }

    /// 整个文件最多等这么久，和 LibreOffice 那边的转换期限一样。
    static let deadline: TimeInterval = 60
    /// PDF 一页的边长上限（200 英寸）。更长的内容 WebKit 自己会拆页，这里先切好。
    static let maxPagePoints: CGFloat = 14_400

    private static var tail: Task<Void, Never>?

    /// 一次只画一个文件：每个文件一个看不见的网页，系统预览要的内存不小。
    static func render(input: URL, output: URL, options: Options) async throws -> [String: Any] {
        let previous = tail
        let job = Task { @MainActor () -> Result<[String: Any], Error> in
            await previous?.value
            do {
                let renderer = await OfficeRenderer(options: options)
                defer { renderer.close() }
                return .success(try await renderer.run(input: input, output: output))
            } catch {
                return .failure(error)
            }
        }
        tail = Task { _ = await job.value }
        return try await job.value.get()
    }

    private let options: Options
    private let web: WKWebView
    /// 正在等系统的哪一样：网页打开，或者切表后工作表的 iframe 加载完。
    private enum Awaiting { case load, frame }
    private var awaiting: Awaiting?
    private var waiter: CheckedContinuation<WKFrameInfo?, Error>?
    /// 最近一次加载完的工作表 iframe，和它显示的那张表的地址；正在等的是哪一张。
    private var sheetFrame: WKFrameInfo?
    private var shownSheet: String?
    private var wantedSheet: String?
    private let started = Date()

    private init(options: Options) async {
        self.options = options
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        if let offline = await Self.offline() { configuration.userContentController.add(offline) }
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.announce, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1400), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "office")
        web.navigationDelegate = self
    }

    private func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "office")
        settle(.failure(CancellationError()))
    }

    private func run(input: URL, output: URL) async throws -> [String: Any] {
        _ = try await wait(for: .load, "open the document") {
            self.web.loadFileURL(input, allowingReadAccessTo: input.deletingLastPathComponent())
        }
        let result: (pdf: Data, reply: [String: Any])
        switch options.kind {
        case .text: result = try await text()
        case .presentation: result = try await slides()
        case .spreadsheet: result = try await sheets()
        }
        do {
            try result.pdf.write(to: output, options: .atomic)
        } catch {
            throw Failure(code: "failed", message: "The PDF could not be saved: \(error.localizedDescription)")
        }
        return result.reply
    }

    // MARK: Word

    /// 手动分页符（`\f`，显示成一个方框）去掉，记下它所在的段落之后（字在它后面时是之前）分页；
    /// 报页宽和上下边距（页面容器的上下内边距）。
    private static let textMarks = """
    (() => {
      const sections = [...document.body.children].filter(e => e.tagName === 'DIV');
      if (sections.length === 0) return null;
      // Screen-only rules enlarge text for reading on a phone (bumpedFont15 and the like, used by older iOS): the
      // page is wanted at the document's own sizes, as it would print.
      for (const style of document.querySelectorAll('style[media="screen"]')) style.disabled = true;
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      const marks = [];
      for (let node = walker.nextNode(); node; node = walker.nextNode()) if (node.data.includes('\\f')) marks.push(node);
      for (const node of marks) {
        const block = node.parentElement.closest('p, div') ?? node.parentElement;
        const before = node.data.indexOf('\\f') === 0 && node.data.replace(/\\f/g, '').trim() !== '';
        node.data = node.data.replace(/\\f/g, '');
        block.dataset.officeBreak = before ? 'before' : 'after';
      }
      const style = getComputedStyle(sections[0]);
      return { width: sections[0].offsetWidth, top: parseFloat(style.paddingTop) || 0, bottom: parseFloat(style.paddingBottom) || 0 };
    })()
    """

    /// 按一页能放的高度（`height`）找分页的地方：不切断一行字、一张图、一行表格，分页符处另起一页。
    /// 回页面的横向位置、宽度和每一页的上下沿，都是网页里的坐标。
    private static let textPages = """
    const sections = [...document.body.children].filter(e => e.tagName === 'DIV');
    const box = sections[0].getBoundingClientRect();
    const start = box.top + scrollY + (parseFloat(getComputedStyle(sections[0]).paddingTop) || 0);
    const forced = [...document.querySelectorAll('[data-office-break]')].map(el => {
      const r = el.getBoundingClientRect();
      return (el.dataset.officeBreak === 'before' ? r.top : r.bottom) + scrollY;
    }).sort((a, b) => a - b);
    const units = [];
    const range = document.createRange();
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (!node.data.trim() || node.parentElement.closest('tr')) continue;
      range.selectNodeContents(node);
      for (const r of range.getClientRects()) if (r.height > 0) units.push([r.top + scrollY, r.bottom + scrollY]);
    }
    for (const el of document.querySelectorAll('img, svg, canvas, tr')) {
      if (el.tagName !== 'TR' && el.closest('tr')) continue;
      const r = el.getBoundingClientRect();
      if (r.height > 0) units.push([r.top + scrollY, r.bottom + scrollY]);
    }
    units.sort((a, b) => a[0] - b[0]);
    const starts = [start];
    let page = start, reach = start, next = 0;
    for (const [top, bottom] of units) {
      while (next < forced.length && forced[next] <= page + 1) next++;
      const breaks = next < forced.length && top >= forced[next] - 1;
      if (top > page + 1 && top >= reach - 1 && (breaks || bottom > page + height)) {
        page = top;
        starts.push(top);
        if (breaks) next++;
      }
      reach = Math.max(reach, bottom);
    }
    return { left: box.left + scrollX, width: box.width,
             pages: starts.map((y, i) => [y, i + 1 < starts.length ? starts[i + 1] : Math.max(reach, y + 1)]) };
    """

    private func text() async throws -> (Data, [String: Any]) {
        guard let marks = try await script(Self.textMarks) as? [String: Any],
              let width = (marks["width"] as? NSNumber)?.doubleValue, width > 0 else {
            throw Failure(code: "invalid-document", message: "iOS could not open the file as a Word document.")
        }
        let size = options.pageSize ?? Self.paper(width: width)
        let top = min(max((marks["top"] as? NSNumber)?.doubleValue ?? 72, 0), size.height / 3)
        let bottom = min(max((marks["bottom"] as? NSNumber)?.doubleValue ?? 72, 0), size.height / 3)
        let height = size.height - top - bottom
        if let fontSize = options.fontSize {
            _ = try await script(body: "document.body.style.fontSize = size + 'px'", arguments: ["size": fontSize])
        }
        guard let layout = try await script(body: Self.textPages, arguments: ["height": height]) as? [String: Any],
              let left = (layout["left"] as? NSNumber)?.doubleValue,
              let pages = layout["pages"] as? [[NSNumber]], !pages.isEmpty else {
            throw Failure(code: "invalid-document", message: "The document has no pages.")
        }
        var pieces: [Data] = []
        for page in pages where page.count == 2 {
            let y = page[0].doubleValue
            pieces.append(try await capture(CGRect(x: left, y: y, width: width,
                                                   height: min(max(page[1].doubleValue - y, 1), height))))
        }
        return (try Self.join(pieces, paper: size, top: top), ["pages": pieces.count])
    }

    /// .doc 里读不到纸张大小时，按系统给的页宽认常见的纸，认不出就按 A 系列的比例。
    private static func paper(width: Double) -> CGSize {
        let known: [(Double, Double)] = [(595, 842), (612, 792), (420, 595), (516, 729), (842, 595), (792, 612)]
        if let match = known.first(where: { abs($0.0 - width) < 3 }) { return CGSize(width: match.0, height: match.1) }
        return CGSize(width: width, height: (width * 2.squareRoot()).rounded())
    }

    // MARK: PowerPoint

    private func slides() async throws -> (Data, [String: Any]) {
        let rects = try await script("""
        [...document.querySelectorAll('div.slide')].map(e => { const r = e.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY, r.width, r.height]; })
        """) as? [[NSNumber]] ?? []
        guard !rects.isEmpty else {
            throw Failure(code: "invalid-document", message: "iOS could not open the file as a presentation.")
        }
        var pieces: [Data] = []
        for rect in rects where rect.count == 4 {
            pieces.append(try await capture(CGRect(x: rect[0].doubleValue, y: rect[1].doubleValue,
                                                   width: rect[2].doubleValue, height: rect[3].doubleValue)))
        }
        return (try Self.join(pieces), ["pages": pieces.count])
    }

    // MARK: Excel

    /// 一张工作表要画的地方：表格和图表合起来的区域，以及表格每一行、每一列的边，都是这张表
    /// 网页里的坐标。列边从不跨列的格子量，量不到的按 `<col>` 的宽度补。
    private static let sheetLayout = """
    (() => {
      const box = el => { const r = el.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY, r.right + scrollX, r.bottom + scrollY]; };
      const grow = (a, b) => a ? [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.max(a[2], b[2]), Math.max(a[3], b[3])] : b;
      const table = document.querySelector('table');
      let area = table ? box(table) : null;
      for (const el of document.querySelectorAll('img, svg, canvas')) { const b = box(el); if (b[2] > b[0] && b[3] > b[1]) area = grow(area, b); }
      const rows = table ? [...table.rows].map(row => { const b = box(row); return [b[1], b[3]]; }) : [];
      const widths = table ? [...table.querySelectorAll('colgroup col')].map(col => parseFloat(col.style.width) || 0) : [];
      const count = widths.length || (table ? Math.max(0, ...[...table.rows].map(r => r.cells.length)) : 0);
      const cols = Array.from({ length: count }, () => null);
      const taken = [];
      if (table) [...table.rows].forEach((row, r) => {
        let c = 0;
        for (const cell of row.cells) {
          while (taken[r] && taken[r].has(c)) c++;
          const across = cell.colSpan || 1, down = cell.rowSpan || 1;
          if (across === 1 && c < count && cols[c] === null) { const b = box(cell); cols[c] = [b[0], b[2]]; }
          for (let k = 1; k < down; k++) for (let j = 0; j < across; j++) (taken[r + k] ??= new Set()).add(c + j);
          c += across;
        }
      });
      let left = table ? box(table)[0] : 0;
      for (let c = 0; c < count; c++) {
        if (cols[c] === null) cols[c] = [left, left + (widths[c] || 0)];
        left = cols[c][1];
      }
      const d = document.documentElement;
      return { area, rows, cols, width: d.scrollWidth, height: d.scrollHeight };
    })()
    """

    /// 标签栏上的一张表：点它的元素、表名、它的网页地址（写在点击事件里）。
    private static let tabList = """
    [...document.querySelectorAll('.TabView')].map(e => [e.id, e.textContent, ((e.getAttribute('onclick') || '').match(/'([^']+)'\\s*\\)/) || [])[1] || ''])
    """

    private func sheets() async throws -> (Data, [String: Any]) {
        let tabs = (try await script(Self.tabList) as? [[String]] ?? []).filter { $0.count == 3 }
        // 只有一张可见的表时没有标签栏，表就是这个网页本身，网页里也没有它的名字。
        let names: [String?] = tabs.isEmpty ? [nil] : tabs.map { $0[1] }
        var targets = Array(names.indices)
        if let sheet = options.sheet, !tabs.isEmpty {
            guard let index = names.firstIndex(where: { $0 == sheet }) else {
                throw Failure(code: "invalid-request", message: "No visible worksheet is named \"\(sheet)\".")
            }
            targets = [index]
        }
        var pieces: [Data] = []
        var pages: [[String: Any]] = []
        for index in targets {
            let frame = tabs.isEmpty ? nil : try await show(tab: tabs[index][0], url: tabs[index][2])
            for piece in try await sheet(in: frame) {
                pieces.append(piece)
                pages.append(names[index].map { ["sheet": $0] } ?? [:])
            }
        }
        guard !pieces.isEmpty else { throw Failure(code: "invalid-document", message: "The workbook has nothing to draw.") }
        return (try Self.join(pieces), ["pages": pages, "sheets": names.map { $0.map { $0 as Any } ?? NSNull() }])
    }

    /// 切到这张表，等它的 iframe 加载完。按地址认：上一张表的报到可能晚到，不能拿它当这一张。
    private func show(tab id: String, url: String) async throws -> WKFrameInfo {
        if let frame = sheetFrame, shownSheet == url, !url.isEmpty { return frame }
        wantedSheet = url.isEmpty ? nil : url
        let frame = try await wait(for: .frame, "show a worksheet") {
            self.web.callAsyncJavaScript("document.getElementById(id).click()", arguments: ["id": id],
                                         in: nil, in: .page) { _ in }
        }
        guard let frame else { throw Failure(code: "failed", message: "The worksheet did not load.") }
        return frame
    }

    /// 一张表画成一页或几页 PDF。表在 iframe 里时先把 iframe 撑到和表一样大，整张表才都画得出来。
    private func sheet(in frame: WKFrameInfo?) async throws -> [Data] {
        guard let layout = try await script(Self.sheetLayout, in: frame) as? [String: Any],
              let width = (layout["width"] as? NSNumber)?.doubleValue,
              let height = (layout["height"] as? NSNumber)?.doubleValue else {
            throw Failure(code: "invalid-document", message: "iOS could not open the file as a workbook.")
        }
        var origin = CGPoint.zero
        if frame != nil {
            let placed = try await script("""
            (() => { const f = document.getElementById('SheetFrame'); f.style.width = '\(width)px'; f.style.height = '\(height)px';
              const r = f.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY]; })()
            """) as? [NSNumber] ?? []
            guard placed.count == 2 else { throw Failure(code: "failed", message: "The worksheet could not be laid out.") }
            origin = CGPoint(x: placed[0].doubleValue, y: placed[1].doubleValue)
            web.frame = CGRect(x: 0, y: 0, width: max(1024, origin.x + width), height: 1400)
            _ = try await script("document.body.offsetHeight")
        }
        let area: CGRect
        if let cells = options.cells {
            area = try Self.region(cells, layout)
        } else if let box = layout["area"] as? [NSNumber], box.count == 4 {
            area = CGRect(x: box[0].doubleValue, y: box[1].doubleValue,
                          width: box[2].doubleValue - box[0].doubleValue, height: box[3].doubleValue - box[1].doubleValue)
        } else {
            return [try await capture(CGRect(origin: origin, size: CGSize(width: 72, height: 72)))]
        }
        var pieces: [Data] = []
        for tile in tiles(area.integral) {
            pieces.append(try await capture(tile.offsetBy(dx: origin.x, dy: origin.y)))
        }
        return pieces
    }

    /// 引擎换算好的行列序号对应的区域。区域超出表格的部分不画（那里没有内容）。
    private static func region(_ cells: Cells, _ layout: [String: Any]) throws -> CGRect {
        let rows = (layout["rows"] as? [[NSNumber]] ?? []).filter { $0.count == 2 }
        let cols = (layout["cols"] as? [[NSNumber]] ?? []).filter { $0.count == 2 }
        guard cells.top < rows.count, cells.left < cols.count else {
            throw Failure(code: "invalid-request", message: "The range lies outside the worksheet's used area.")
        }
        let bottom = min(cells.bottom, rows.count - 1), right = min(cells.right, cols.count - 1)
        let x = cols[cells.left][0].doubleValue, y = rows[cells.top][0].doubleValue
        return CGRect(x: x, y: y, width: cols[right][1].doubleValue - x, height: rows[bottom][1].doubleValue - y)
    }

    /// 把区域切成每块都在像素上限以内、也不超过 PDF 页长上限的几块，从上到下、从左到右。
    private func tiles(_ area: CGRect) -> [CGRect] {
        var tileWidth = Self.maxPagePoints, tileHeight = Self.maxPagePoints
        if let tile = options.tile, tile.dpi > 0 {
            let scale = tile.dpi / 72
            let wide = min(Int((area.width * scale).rounded(.up)), tile.maxDimension)
            let tall = min(tile.maxDimension, tile.maxPixels / max(wide, 1))
            tileWidth = min(tileWidth, (Double(wide) / scale).rounded(.down))
            tileHeight = min(tileHeight, (Double(tall) / scale).rounded(.down))
        }
        guard tileWidth >= 1, tileHeight >= 1, area.width > 0, area.height > 0 else { return [area] }
        var tiles: [CGRect] = []
        var y = area.minY
        while y < area.maxY {
            var x = area.minX
            let height = min(tileHeight, area.maxY - y)
            while x < area.maxX {
                let width = min(tileWidth, area.maxX - x)
                tiles.append(CGRect(x: x, y: y, width: width, height: height))
                x += width
            }
            y += height
        }
        return tiles
    }

    // MARK: Helpers

    private func capture(_ rect: CGRect) async throws -> Data {
        let configuration = WKPDFConfiguration()
        configuration.rect = rect
        do {
            return try await web.pdf(configuration: configuration)
        } catch {
            throw Failure(code: "failed", message: "iOS could not draw the document: \(error.localizedDescription)")
        }
    }

    /// 几份 PDF 的页按顺序拼成一份，原样矢量。给了纸张时每一页放到纸上，离上沿 `top`。
    private static func join(_ pieces: [Data], paper: CGSize? = nil, top: CGFloat = 0) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw Failure(code: "failed", message: "The PDF could not be assembled.")
        }
        for piece in pieces {
            guard let provider = CGDataProvider(data: piece as CFData), let document = CGPDFDocument(provider) else { continue }
            for number in stride(from: 1, through: document.numberOfPages, by: 1) {
                guard let page = document.page(at: number) else { continue }
                var box = page.getBoxRect(.mediaBox)
                guard let paper else {
                    context.beginPage(mediaBox: &box)
                    context.drawPDFPage(page)
                    context.endPage()
                    continue
                }
                var sheet = CGRect(origin: .zero, size: paper)
                context.beginPage(mediaBox: &sheet)
                context.saveGState()
                // PDF 的原点在左下角。截下来的页面里还画着框外的东西，只留框里的。
                context.clip(to: CGRect(x: 0, y: paper.height - top - box.height, width: box.width, height: box.height))
                context.translateBy(x: -box.minX, y: paper.height - top - box.height - box.minY)
                context.drawPDFPage(page)
                context.restoreGState()
                context.endPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    private func script(_ source: String, in frame: WKFrameInfo? = nil) async throws -> Any? {
        try await script(body: "return (\n" + source + "\n)", in: frame)
    }

    private func script(body: String, arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil) async throws -> Any? {
        do {
            return try await web.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: .page)
        } catch {
            throw Failure(code: "failed", message: "iOS could not read the converted document: \(error.localizedDescription)")
        }
    }

    /// 等系统回话，最晚到整个文件的期限。系统的预览在后台没有保活时会停住，超时说清楚为什么。
    private func wait(for what: Awaiting, _ doing: String, _ start: () -> Void) async throws -> WKFrameInfo? {
        let remaining = max(Self.deadline - Date().timeIntervalSince(started), 0)
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            let away = UIApplication.shared.applicationState == .background
            self.settle(.failure(Failure(code: "timeout", message: away
                ? "iOS paused the document viewer while the app was in the background. Retry once the app is open, or turn on background keep-alive in the app's settings."
                : "iOS took longer than \(Int(Self.deadline)) seconds to \(doing).")))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { done in
            awaiting = what
            waiter = done
            start()
        }
    }

    private func settle(_ result: Result<WKFrameInfo?, Error>) {
        guard let waiter else { return }
        self.waiter = nil
        awaiting = nil
        waiter.resume(with: result)
    }

    /// 每个网页（含工作表的 iframe）加载完就报到一次。
    private static let announce = """
    (() => {
      const say = () => window.webkit.messageHandlers.office.postMessage(location.href);
      if (document.readyState === 'complete') say(); else window.addEventListener('load', say);
    })();
    """

    /// 拦掉文档里指向网络的东西（远程图片之类），看不见的网页不该替文档联网。
    private static var offlineRules: WKContentRuleList?
    private static func offline() async -> WKContentRuleList? {
        if let rules = offlineRules { return rules }
        let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "office-renderer-offline",
            encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#)
        offlineRules = rules
        return rules
    }
}

extension OfficeRenderer: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if awaiting == .load { settle(.success(nil)) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        opening(failed: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        opening(failed: error)
    }

    private func opening(failed error: Error) {
        guard awaiting == .load else { return }
        settle(.failure(Failure(code: "invalid-document", message: "iOS could not open the file: \(error.localizedDescription)")))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        settle(.failure(Failure(code: "failed", message: "iOS's document viewer stopped while drawing the file; it may be too large.")))
    }
}

extension OfficeRenderer: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !message.frameInfo.isMainFrame else { return }
        let url = message.body as? String
        sheetFrame = message.frameInfo
        shownSheet = url
        if awaiting == .frame, wantedSheet == nil || url == wantedSheet { settle(.success(message.frameInfo)) }
    }
}

/// `WKUserContentController` 强引用它的消息处理者，这里断开，网页才放得掉。
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

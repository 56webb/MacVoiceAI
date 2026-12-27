import Foundation

// MARK: - 跨領域提示詞專家與「不貼入幽靈補完膠囊」資料模型（Mac / iOS 共用規格 v1.1.0）

public struct ExpertCoachingChip: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let append_text: String
    public let covered_patterns: [String]
    public let boost_patterns: [String]?

    public var appendText: String { append_text }

    public init(
        id: String,
        label: String,
        append_text: String,
        covered_patterns: [String],
        boost_patterns: [String] = []
    ) {
        self.id = id
        self.label = label
        self.append_text = append_text
        self.covered_patterns = covered_patterns
        self.boost_patterns = boost_patterns
    }
}

public struct ExpertDomainDefinition: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let badge: String
    public let priority: Int
    public let app_hints: [String]
    public let keyword_triggers: [String]
    public let expert_rules: [String]
    public let coaching_chips: [ExpertCoachingChip]
}

private struct ExpertDomainsFilePayload: Codable {
    let version: String
    let domains: [ExpertDomainDefinition]
}

public struct DomainCoachResult: Equatable, Sendable {
    public let domainID: String
    public let name: String
    public let badge: String
    public let expertRules: [String]
    /// 尚未被使用者寫到的前 3 個幽靈補完建議（僅供畫面參考，按 Tab／貼上絕不包含）
    public let missingChips: [ExpertCoachingChip]
}

/// 0ms 本地領域偵測與缺漏提示詞教練（優先載入共用 expert_domains.json，無檔案時使用內建同步快照）
public final class ExpertDomainCoach: @unchecked Sendable {
    public static let shared = ExpertDomainCoach()

    private let domains: [ExpertDomainDefinition]

    private init() {
        if let loaded = Self.loadFromDisk(), !loaded.isEmpty {
            self.domains = loaded
        } else {
            self.domains = Self.builtInDomains
        }
    }

    /// 所有可供使用者手動切換的專家領域清單
    public var allDomains: [ExpertDomainDefinition] { domains }

    /// 依領域 ID 取得對應顯示徽章（例如 "coding" → "💻 程式專家"）
    public func badge(forDomainID id: String) -> String {
        if id == "auto" { return "✨ 自動偵測" }
        if id == "none" { return "💬 通用模式" }
        return domains.first(where: { $0.id == id })?.badge ?? "✨ 自動偵測"
    }

    /// 立即分析使用者關鍵字＋前景 App，回傳最符合的領域與尚未覆蓋的幽靈補完建議（< 0.5ms）；支援手動鎖定 domainOverride
    public func analyze(
        keywords: String,
        appName: String = "",
        screenContext: String? = nil,
        maxChips: Int = 3,
        domainOverride: String? = nil
    ) -> DomainCoachResult? {
        let kw = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        let override = (domainOverride ?? "auto").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if override == "none" {
            return nil
        }

        // 手動鎖定特定領域：即使輸入為空或未命中觸發詞，依然顯示該領域與對應晶片
        if override != "auto", let forced = domains.first(where: { $0.id == override }) {
            let kwLower = kw.lowercased()
            var scored: [(boostHits: Int, index: Int, chip: ExpertCoachingChip)] = []
            for (idx, chip) in forced.coaching_chips.enumerated() {
                let alreadyCovered = !kwLower.isEmpty && chip.covered_patterns.contains { kwLower.contains($0.lowercased()) }
                if alreadyCovered { continue }
                let boostHits = kwLower.isEmpty ? 0 : (chip.boost_patterns ?? []).reduce(0) { acc, pat in
                    acc + (kwLower.contains(pat.lowercased()) ? 1 : 0)
                }
                scored.append((boostHits: boostHits, index: idx, chip: chip))
            }
            scored.sort { lhs, rhs in
                if lhs.boostHits != rhs.boostHits { return lhs.boostHits > rhs.boostHits }
                return lhs.index < rhs.index
            }
            return DomainCoachResult(
                domainID: forced.id,
                name: forced.name,
                badge: forced.badge,
                expertRules: Array(forced.expert_rules.prefix(2)),
                missingChips: scored.prefix(maxChips).map(\.chip)
            )
        }

        guard !kw.isEmpty else { return nil }

        let kwLower = kw.lowercased()
        let appLower = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ctxLower = (screenContext ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var bestDomain: ExpertDomainDefinition?
        var bestScore: Double = 0
        var bestKwHits = 0

        for dom in domains {
            var score: Double = 0
            let kwHits = dom.keyword_triggers.reduce(0) { acc, trigger in
                acc + (kwLower.contains(trigger.lowercased()) ? 1 : 0)
            }
            score += Double(kwHits) * 3.0

            if !appLower.isEmpty {
                let appMatch = dom.app_hints.contains { hint in
                    let h = hint.lowercased()
                    return appLower.contains(h) || h.contains(appLower)
                }
                if appMatch {
                    score += 1.2
                }
            }

            if !ctxLower.isEmpty && kwHits == 0 {
                let ctxHits = dom.keyword_triggers.reduce(0) { acc, trigger in
                    acc + (ctxLower.contains(trigger.lowercased()) ? 1 : 0)
                }
                score += min(0.8, Double(ctxHits) * 0.25)
            }

            if score >= 1.2 {
                let total = score + Double(dom.priority) / 1000.0
                if total > bestScore {
                    bestScore = total
                    bestDomain = dom
                    bestKwHits = kwHits
                }
            }
        }

        // 有前景上文且輸入簡短（<= 20 字）又未命中領域關鍵字（如 O X、1讚 2先pass、後面先緩緩）：
        // 不靠硬編碼詞表，直接標示「🎯 銜接上文」並交由模型原生理解，不誤塞程式／除錯晶片
        if !ctxLower.isEmpty && bestKwHits == 0 && kw.count <= 20 {
            return DomainCoachResult(
                domainID: "context_reply",
                name: "銜接上文回覆",
                badge: "🎯 銜接上文",
                expertRules: [],
                missingChips: []
            )
        }

        guard let matched = bestDomain else { return nil }

        // 只顯示使用者尚未寫到的項目，並依 boost_patterns 讓最切題的建議優先浮上來
        var scored: [(boostHits: Int, index: Int, chip: ExpertCoachingChip)] = []
        for (idx, chip) in matched.coaching_chips.enumerated() {
            let alreadyCovered = chip.covered_patterns.contains { kwLower.contains($0.lowercased()) }
            if alreadyCovered { continue }
            let boostHits = (chip.boost_patterns ?? []).reduce(0) { acc, pat in
                acc + (kwLower.contains(pat.lowercased()) ? 1 : 0)
            }
            scored.append((boostHits: boostHits, index: idx, chip: chip))
        }
        scored.sort { lhs, rhs in
            if lhs.boostHits != rhs.boostHits {
                return lhs.boostHits > rhs.boostHits
            }
            return lhs.index < rhs.index
        }
        let uncovered = scored.prefix(maxChips).map(\.chip)

        return DomainCoachResult(
            domainID: matched.id,
            name: matched.name,
            badge: matched.badge,
            expertRules: Array(matched.expert_rules.prefix(2)),
            missingChips: uncovered
        )
    }

    private static func loadFromDisk() -> [ExpertDomainDefinition]? {
        var candidates: [URL] = []
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(appSupport.appendingPathComponent("MacVoiceAI/PromptKeyEngine/expert_domains.json"))
        }
        let cwd = FileManager.default.currentDirectoryPath
        candidates.append(URL(fileURLWithPath: cwd).appendingPathComponent("PromptKeyEngine/expert_domains.json"))
        if let bundleURL = Bundle.main.url(forResource: "expert_domains", withExtension: "json") {
            candidates.append(bundleURL)
        }

        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let payload = try? JSONDecoder().decode(ExpertDomainsFilePayload.self, from: data) {
                return payload.domains
            }
        }
        return nil
    }

    /// 內建 7 大領域專家庫快照 v1.1.0（與 expert_domains.json 完全一致，確保 Mac/iOS 離線零依賴即開即用）
    public static let builtInDomains: [ExpertDomainDefinition] = [
        ExpertDomainDefinition(
            id: "debugging",
            name: "除錯與排查",
            badge: "🔧 除錯專家",
            priority: 100,
            app_hints: ["Terminal", "iTerm2", "Warp", "Console", "Xcode", "Cursor", "Antigravity"],
            keyword_triggers: [
                "bug", "error", "exception", "traceback", "crash", "lag", "卡", "頓",
                "報錯", "錯誤", "失敗", "閃退", "黑屏", "全黑", "白屏", "卡死", "沒反應",
                "打不開", "開不了", "除錯", "排查", "查原因", "異常", "修這", "修掉", "無效",
                "401", "403", "404", "429", "500", "timeout", "超時", "oom", "斷線", "無法", "日誌", "log"
            ],
            expert_rules: [
                "將問題精煉為清楚的故障現象與排查請求，強調先從底層程式碼、系統日誌與近期異動交叉定位根因並列出分析討論，確認前勿擅自修改檔案或設定。",
                "若前景畫面含具體錯誤碼、檔案名或行號，自然融入提問中，並可要求同時提供最小風險的止血或回滾方案。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "debug_error_msg", label: "附錯誤訊息／檔名", append_text: "附上實際錯誤訊息與檔案位置", covered_patterns: ["錯誤訊息", "報錯", "traceback", "error", "code", "行", ".swift", ".py", ".ts", "http"], boost_patterns: ["報錯", "閃退", "crash", "exception", "失敗"]),
                ExpertCoachingChip(id: "debug_timeline", label: "比對日誌與近期異動", append_text: "交叉比對錯誤日誌、近期部署與設定異動，列出最可能根因與最小風險止血方案", covered_patterns: ["比對日誌", "交叉比對", "近期異動", "回滾", "止血"], boost_patterns: ["線上", "部署", "更新", "突然", "原本正常", "500", "timeout", "超時", "oom", "斷線"]),
                ExpertCoachingChip(id: "debug_repro", label: "補重現步驟", append_text: "依操作步驟協助排查重現條件", covered_patterns: ["步驟", "重現", "點", "操作", "之後", "啟動", "輸入"], boost_patterns: ["全黑", "黑屏", "白屏", "卡死", "沒反應", "打不開"]),
                ExpertCoachingChip(id: "debug_readonly", label: "先分析不動程式", append_text: "先查明根因討論，確認前別動程式碼", covered_patterns: ["別改", "別動", "不要改", "不要動", "先查", "先討論", "唯讀"]),
                ExpertCoachingChip(id: "debug_expected", label: "預期 vs 實際行為", append_text: "對照預期行為與目前實際異常表現", covered_patterns: ["預期", "原本", "應該", "結果", "變成"])
            ]
        ),
        ExpertDomainDefinition(
            id: "video_gen",
            name: "AI 影片生成",
            badge: "🎬 影片專家",
            priority: 95,
            app_hints: [],
            keyword_triggers: [
                "影片", "視頻", "做影片", "生影片", "運鏡", "分鏡", "電影感", "動畫",
                "veo", "sora", "kling", "runway", "omni", "轉場", "慢動作", "縮時",
                "剪輯", "mv", "短片", "reels", "shorts", "鏡頭推進", "環繞鏡頭", "秒數",
                "一鏡到底", "推軌"
            ],
            expert_rules: [
                "採用專業分鏡表（Shot-List）結構組織提示詞：明確寫出「鏡位與單一運鏡、主體連續動作、明確布光與戲劇光影、節奏與原生音效／環境音」。",
                "避免抽象形容詞，改用具體動詞與攝影機語言（例如 35mm 底片質感、緩慢推軌、實時節奏或分段動作）。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "vid_camera", label: "指定運鏡與鏡位", append_text: "使用中景35mm鏡頭緩慢推進", covered_patterns: ["運鏡", "推進", "拉遠", "環繞", "手持", "俯拍", "特寫", "中景", "遠景", "廣角", "35mm", "航拍", "推軌", "一鏡到底"]),
                ExpertCoachingChip(id: "vid_pacing", label: "秒數分段與節奏", append_text: "6秒實時自然節奏並分0-3秒與3-6秒動作", covered_patterns: ["秒", "慢動作", "縮時", "節奏", "分段", "fps", "轉場"], boost_patterns: ["短片", "reels", "shorts", "廣告", "轉場"]),
                ExpertCoachingChip(id: "vid_lighting", label: "電影光影與色調", append_text: "電影級明確單向側光與克制色調氛圍", covered_patterns: ["光", "逆光", "霓虹", "黃昏", "夜景", "色調", "暖色", "冷色", "電影感", "陰影"], boost_patterns: ["夜景", "電影", "氛圍", "雨", "人像"]),
                ExpertCoachingChip(id: "vid_audio", label: "原生音效與環境音", append_text: "搭配自然同步音效與背景環境音", covered_patterns: ["音效", "環境音", "配樂", "旁白", "台詞", "聲音", "sfx", "雨聲", "風聲"], boost_patterns: ["veo", "sora", "omni", "mv", "故事"])
            ]
        ),
        ExpertDomainDefinition(
            id: "image_edit",
            name: "AI 修圖編修",
            badge: "🎨 修圖專家",
            priority: 92,
            app_hints: ["Adobe Photoshop", "Pixelmator Pro", "Lightroom", "Preview"],
            keyword_triggers: [
                "修圖", "改圖", "換背景", "去背", "換裝", "換衣服", "人像", "磨皮",
                "光影", "調色", "擴圖", "局部修改", "移除路人", "去路人", "修掉", "照片背景",
                "臉不要變", "人不要變", "保留主體", "商品圖修", "補光", "風格轉換", "換畫風", "換材質", "光影融合"
            ],
            expert_rules: [
                "採用自然語言「精準改動＋嚴格鎖定」框架：先寫明要修改的物件、材質或環境光影方向，再明確鎖定原圖五官／商品字樣、構圖比例與焦距不變。",
                "強調自然環境色溫與真實接觸陰影融合，保留皮膚與物體原生紋理，避免過度磨皮或塑膠感。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "edit_lock", label: "鎖定主體五官不變", append_text: "嚴格保留原人物五官髮型姿勢與主體細節不變", covered_patterns: ["不變", "保留", "鎖定", "五官", "人臉", "原貌", "主體", "不要變"], boost_patterns: ["人像", "換裝", "換衣服", "換背景", "補光", "磨皮"]),
                ExpertCoachingChip(id: "edit_light", label: "融合光源與真實陰影", append_text: "匹配新環境光源方向與色溫並補上真實接觸陰影，保留自然材質不塑膠", covered_patterns: ["光", "陰影", "色溫", "反射", "打光", "補光", "暖光", "自然光"], boost_patterns: ["換背景", "照片背景", "去背", "合成", "商品圖修"]),
                ExpertCoachingChip(id: "edit_style_keep", label: "保留構圖僅轉畫風", append_text: "嚴格維持原圖物件位置與構圖比例，僅轉換指定畫風或材質", covered_patterns: ["僅轉換", "保留構圖", "維持原圖物件", "構圖不變"], boost_patterns: ["風格", "畫風", "轉成", "改成", "動漫", "油畫", "插畫", "日系", "材質", "質感"]),
                ExpertCoachingChip(id: "edit_frame", label: "維持原構圖與景深", append_text: "維持原圖鏡頭角度構圖比例與景深", covered_patterns: ["構圖", "比例", "焦距", "景深", "角度", "16:9", "9:16", "4:3"]),
                ExpertCoachingChip(id: "edit_single", label: "單次只改指定區域", append_text: "其餘非指定區域維持原圖質感不重繪", covered_patterns: ["只改", "局部", "其餘", "區域", "不重繪"], boost_patterns: ["移除路人", "去路人", "修掉", "局部修改"])
            ]
        ),
        ExpertDomainDefinition(
            id: "image_gen",
            name: "AI 生圖設計",
            badge: "🖼️ 生圖專家",
            priority: 88,
            app_hints: [],
            keyword_triggers: [
                "生圖", "畫一張", "生成圖片", "海報", "插畫", "封面圖", "封面", "logo", "icon",
                "midjourney", "nano banana", "flux", "寫實風", "日系", "賽博龐克",
                "產品圖", "商品照", "商業攝影", "示意圖", "概念圖", "banner", "主視覺",
                "棚拍", "留白", "寫真", "底片", "35mm", "電影海報"
            ],
            expert_rules: [
                "以「主體與姿態、環境與構圖留白、鏡頭焦段與景深、明確布光與真實材質、畫幅比例與排除雜訊」五要素用自然語言展開具體視覺描述。",
                "拒絕空泛詞彙（如超高清、大師級），改為指定具體布光（如三點棚拍柔光或單向戲劇側光）、底片／真實紋理與畫面無亂碼文字約束。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "gen_studio_light", label: "三點棚拍／戲劇布光", append_text: "採用三點棚拍柔光或明確單向戲劇光影，呈現自然材質與細膩質感不塑膠", covered_patterns: ["棚拍", "三點", "柔光", "側光", "逆光", "布光", "打光", "光影", "戲劇光", "自然光"], boost_patterns: ["產品圖", "商品照", "商業攝影", "主視覺", "寫實風", "寫真"]),
                ExpertCoachingChip(id: "gen_negative_space", label: "大面積留白給文案", append_text: "畫面刻意保留大面積乾淨留白空間，方便後續放標題或產品文案", covered_patterns: ["留白", "版面空間", "放標題", "放文案", "負空間"], boost_patterns: ["海報", "封面", "封面圖", "banner", "主視覺", "廣告", "電影海報"]),
                ExpertCoachingChip(id: "gen_ratio", label: "指定畫幅比例", append_text: "畫幅比例16:9高解析度構圖平衡清晰", covered_patterns: ["16:9", "9:16", "1:1", "4:3", "3:4", "比例", "直式", "橫式", "正方形"]),
                ExpertCoachingChip(id: "gen_film_look", label: "35mm底片自然質感", append_text: "35mm底片攝影自然顆粒感、f/2.8淺景深與克制電影調色", covered_patterns: ["35mm", "50mm", "85mm", "底片", "膠片", "淺景深", "景深", "焦段", "鏡頭", "微距"], boost_patterns: ["寫實", "街拍", "寫真", "日系", "電影", "攝影", "氛圍", "街景"]),
                ExpertCoachingChip(id: "gen_neg", label: "排除亂碼文字浮水印", append_text: "畫面乾淨不要出現亂碼文字與浮水印", covered_patterns: ["無文字", "不要字", "浮水印", "乾淨", "排除"], boost_patterns: ["logo", "icon", "海報", "封面", "banner"])
            ]
        ),
        ExpertDomainDefinition(
            id: "ui_design",
            name: "UI / 網頁設計",
            badge: "🧩 UI 專家",
            priority: 84,
            app_hints: ["Figma", "Sketch", "Framer"],
            keyword_triggers: [
                "ui", "ux", "介面", "排版", "網頁", "首頁", "landing", "按鈕", "卡片",
                "深色模式", "暗黑模式", "配色", "設計系統", "設計稿", "mockup", "響應式",
                "手機版", "選單", "導覽列", "彈窗", "視窗", "縮放", "拖拉", "寬度", "高度", "視窗大小",
                "hud", "字體", "儀表板", "dashboard", "側邊欄", "版面"
            ],
            expert_rules: [
                "明確點出視覺層級、留白呼吸感、配色與對比、關鍵互動狀態（點擊／懸停／載入／空狀態）以及桌面與手機響應式流暢度。",
                "要求設計克制耐看、資訊聚焦，避免多層巢狀卡片、廉價漸層或罐頭套版感。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "ui_mobile", label: "手機響應式與手感", append_text: "兼顧手機版單手操作與滑動順暢不卡頓", covered_patterns: ["手機", "響應式", "rwd", "行動版", "順暢", "單手", "ios"], boost_patterns: ["網頁", "首頁", "landing", "選單", "導覽列"]),
                ExpertCoachingChip(id: "ui_theme", label: "指定配色與風格", append_text: "指定深色極簡配色與清晰文字對比層級", covered_patterns: ["深色", "淺色", "暗黑", "配色", "風格", "極簡", "毛玻璃", "對比"], boost_patterns: ["設計系統", "設計稿", "儀表板", "dashboard"]),
                ExpertCoachingChip(id: "ui_states", label: "補互動與空狀態", append_text: "涵蓋載入中錯誤提示與空狀態畫面設計", covered_patterns: ["狀態", "載入", "動畫", "互動", "回饋", "提示", "空狀態"], boost_patterns: ["按鈕", "彈窗", "hud", "卡片", "儀表板"]),
                ExpertCoachingChip(id: "ui_anti", label: "避免雜亂套版感", append_text: "拒絕罐頭套版與多層巢狀卡片保持留白", covered_patterns: ["留白", "乾淨", "不要花俏", "套版", "極簡", "克制"], boost_patterns: ["landing", "首頁", "排版", "版面"])
            ]
        ),
        ExpertDomainDefinition(
            id: "coding",
            name: "程式開發與重構",
            badge: "💻 程式專家",
            priority: 78,
            app_hints: ["Xcode", "Cursor", "Visual Studio Code", "Code", "Antigravity", "PyCharm", "WebStorm"],
            keyword_triggers: [
                "程式", "程式碼", "重構", "實作", "開發", "api", "資料庫", "sql", "sqlite",
                "python", "swift", "typescript", "react", "next", "vercel", "git", "commit",
                "測試", "單元測試", "架構", "效能", "快取", "登入", "jwt", "權限", "腳本",
                "模組", "函式", "套件", "uv", "部署", "cli", "webhook", "串流",
                "規格", "規格書", "spec", "pr", "review", "審查", "健檢", "基準", "benchmark",
                "p95", "延遲", "瓶頸", "資安", "漏洞", "遷移", "升級"
            ],
            expert_rules: [
                "以資深工程師規格化語氣組織需求：清楚界定目標功能、相容性與邊界條件，並依任務性質要求「先訪談釐清再寫規格書」、「先量測基準再優化」或「依嚴重度分級審查」。",
                "優先要求先列出受影響檔案與實作計畫討論，並補上關鍵邊界情境測試，避免未確認前大改既有功能。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "code_plan", label: "先列修改計畫討論", append_text: "動手前先列出受影響檔案與實作計畫給我確認", covered_patterns: ["計畫", "規劃", "草案", "先討論", "先確認", "別直接改", "再動手"]),
                ExpertCoachingChip(id: "code_interview", label: "先訪談我再寫規格書", append_text: "先透過提問釐清我的需求取捨與邊界情境，全部確認後再整理成規格書", covered_patterns: ["訪談", "先問我", "提問釐清", "問我問題"], boost_patterns: ["新功能", "規格", "規劃", "架構", "設計", "重構", "開發", "遷移", "系統"]),
                ExpertCoachingChip(id: "code_benchmark", label: "先量測基準再優化", append_text: "優化前先量測目前基準數據與瓶頸，只保留有實測改善的改動", covered_patterns: ["基準", "benchmark", "量測", "實測", "profiling", "p95"], boost_patterns: ["優化", "效能", "加速", "慢", "延遲", "瓶頸", "快取", "記憶體", "sql", "資料庫"]),
                ExpertCoachingChip(id: "code_severity", label: "依嚴重度分級審查", append_text: "依高／中／低嚴重度分級列出潛在風險、漏洞與資安問題，先不改碼", covered_patterns: ["嚴重度", "分級", "高/中/低", "高中低", "先不改碼"], boost_patterns: ["審查", "review", "pr", "檢視", "健檢", "檢查", "資安", "安全", "漏洞", "權限", "jwt", "登入"]),
                ExpertCoachingChip(id: "code_test", label: "補自動化單元測試", append_text: "補上涵蓋邊界情境的自動化單元測試並驗證通過", covered_patterns: ["測試", "test", "驗證", "壓測", "e2e"]),
                ExpertCoachingChip(id: "code_compat", label: "不破壞現有功能", append_text: "保持既有API與功能向後相容不破壞原本流程", covered_patterns: ["相容", "不破壞", "不動原", "保留原", "別動"], boost_patterns: ["重構", "遷移", "升級", "api"]),
                ExpertCoachingChip(id: "code_stack", label: "明確環境與套件限制", append_text: "遵守現有技術棧與環境規範不任意引入重型依賴", covered_patterns: ["uv", "venv", "swift", "python", "typescript", "零依賴", "套件", "框架"])
            ]
        ),
        ExpertDomainDefinition(
            id: "writing_research",
            name: "文案與研究分析",
            badge: "✍️ 文案研究專家",
            priority: 70,
            app_hints: ["Notion", "Notes", "備忘錄", "Slack", "Mail", "郵件", "LINE", "Pages", "Microsoft Word"],
            keyword_triggers: [
                "文案", "改寫", "潤飾", "信件", "回信", "回覆", "公告", "貼文", "簡報",
                "提案", "分析", "比較", "研究", "整理", "摘要", "總結", "攻略", "策略",
                "賺錢", "定價", "商業模式", "行程", "推薦", "翻譯", "日誌", "報告", "企劃",
                "決策", "評估", "盲點", "批判", "週報", "會議紀錄", "大綱", "訪綱"
            ],
            expert_rules: [
                "明確點出目標讀者、期望輸出結構（固定分段標題、對照表或精簡條列）以及道地台灣自然語氣（平鋪直敘、拒絕浮誇套話）。",
                "若屬策略評估、提案或研究比較，要求先抓出隱藏假設與反方盲點，再列出具體取捨、風險與可落地的下一步。"
            ],
            coaching_chips: [
                ExpertCoachingChip(id: "write_redteam", label: "先抓盲點與反方觀點", append_text: "先點出我方案中隱藏的假設盲點、反方觀點與最可能失敗的風險", covered_patterns: ["盲點", "反方", "風險", "缺點", "缺漏", "限制", "反例", "避坑", "取捨", "假設"], boost_patterns: ["提案", "策略", "分析", "決策", "評估", "商業", "定價", "方案", "賺錢", "企劃", "比較", "攻略"]),
                ExpertCoachingChip(id: "write_sections", label: "固定分段標題輸出", append_text: "以固定分段標題結構呈現（重點摘要、關鍵數據、具體行動項）", covered_patterns: ["分段", "標題", "表格", "條列", "結構", "大綱", "章節", "字數"], boost_patterns: ["報告", "簡報", "摘要", "總結", "整理", "週報", "日誌", "會議紀錄", "研究"]),
                ExpertCoachingChip(id: "write_audience", label: "指定讀者與語氣", append_text: "對象為台灣一般讀者或上班族，用詞自然親切不浮誇", covered_patterns: ["對象", "讀者", "客戶", "老闆", "同事", "工程師", "台灣", "受眾"], boost_patterns: ["文案", "信件", "回信", "回覆", "公告", "貼文", "改寫", "潤飾"]),
                ExpertCoachingChip(id: "write_cta", label: "附具體下一步行動", append_text: "最後整理出可立刻執行的下一步清單", covered_patterns: ["步驟", "下一步", "行動", "執行", "路線", "清單"])
            ]
        )
    ]
}

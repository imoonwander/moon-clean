import Foundation

public enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en
}

public enum L10n {
    public static var defaults: UserDefaults = .standard
    private static let selectionKey = "appLanguage"

    public static var selection: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: selectionKey) ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: selectionKey) }
    }

    public static var resolved: AppLanguage {
        switch selection {
        case .en: return .en
        case .zhHans: return .zhHans
        case .system:
            let preferred = Locale.preferredLanguages.first ?? ""
            return preferred.hasPrefix("zh") ? .zhHans : .en
        }
    }

    public static var locale: Locale {
        resolved == .en ? Locale(identifier: "en_US") : Locale(identifier: "zh_CN")
    }

    public static func text(_ source: String, language: AppLanguage? = nil) -> String {
        let resolvedLanguage = language ?? resolved
        let effective: AppLanguage
        switch resolvedLanguage {
        case .en: effective = .en
        case .zhHans: effective = .zhHans
        case .system:
            let preferred = Locale.preferredLanguages.first ?? ""
            effective = preferred.hasPrefix("zh") ? .zhHans : .en
        }
        guard effective == .en else { return source }
        if let exact = exact[source] { return exact }
        return rewrite(source) ?? source
    }

    static func englishCoverageIssues() -> [String] {
        exact.compactMap { key, value in
            if key == value { return "unchanged: " + key }
            if value.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains(Int($0.value)) }) { return "han: " + key + " => " + value }
            return nil
        }
    }

    private static let exact: [String: String] = {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return decoded.merging([
            "报告": "Reports", "空间报告": "Storage reports", "文件夹": "Folder", "单个应用": "Single app",
            "应用清单": "Installed apps", "开发与 AI 工具": "Developer & AI tools", "综合体检": "Combined report",
            "直属目录、大文件、类型和文件年龄": "Top items, large files, types and age",
            "应用本体、运行状态和关联数据": "Bundle, running state and related data",
            "检查 /Applications 中的应用与使用记录": "Apps in /Applications and usage metadata",
            "区分缓存、依赖、会话和配置": "Caches, dependencies, sessions and settings",
            "主目录、应用与工具目录，可能需要几分钟": "Home, apps and tools. May take a few minutes.",
            "报告生成失败，请检查扫描范围与报告目录权限。": "Report failed. Check scan scope and report directory access.",
            "只读分析 · HTML 供你查看，JSON 供 Agent 分析": "Read-only · HTML for you, JSON for your agent",
            "查看 Skill": "Show Skill", "分析范围": "Scope", "隐藏名称和路径": "Hide names and paths",
            "保留容量与分类，分享前请复核。": "Sizes and categories remain. Review before sharing.",
            "原始报告包含本机路径，请勿公开。": "Includes local paths. Keep both files private.",
            "选择并生成报告…": "Choose and generate…", "生成空间报告": "Generate report", "本机报告": "Local reports",
            "刷新报告": "Refresh reports", "请使用构建脚本生成完整 App。": "Use the build script to bundle the Skill.",
            "从一个文件夹开始": "Start with a folder", "App 与 Skill 生成的报告都会保存在这里。": "Reports from the app and Skill appear here.",
            "打开": "Open", "无法打开报告": "Could not open report", "检查空间": "Inspect storage",
            "空间检查": "Storage", "管理": "Manage", "搜索名称或路径": "Search name or path",
            "可选占用": "Selectable size", "仅可选择": "Selectable only", "没有匹配的项目": "No results", "选择文件夹…": "Choose folder…",
            "取消选择": "Clear selection", "应用占用": "App size", "扫描遗漏": "Read gaps",
            "最近一次": "Latest", "读取遗漏": "Read gaps", "检查缓存与日志": "Review caches and logs",
            "仅供参考，处理前需重新核对。": "Snapshot only. Recheck before making changes.",
            "当前占用": "Size", "文件数量": "Files", "目录数量": "Folders", "应用数量": "Apps",
            "已识别关联数据": "Related data", "关联路径": "Related paths", "运行状态": "Status", "未运行": "Stopped",
            "已隐藏": "Hidden", "识别目录": "Folders", "磁盘已用": "Used", "主目录占用": "Home",
            "已脱敏": "Redacted", "本机私密": "Private"
        ]) { existing, _ in existing }
    }()

private static let patternPairs: [(String, String)] = [
    (#"^磁盘已用 (\d+)%$"#, "Disk $1% used"),
    (#"^已测 (\d+)/(\d+) 个应用 · 读取遗漏 (\d+)$"#, "Measured $1/$2 apps · $3 read gaps"),
    (#"^上次看板扫描记录了 (\d+) 处读取遗漏。详细路径未保存在汇总中，请更新看板查看。$"#, "The last overview recorded $1 read gaps. Paths are not kept in the summary. Refresh the overview to see them."),
    (#"^上次范围内 (\d+) 项 · $"#, "Last scope: $1 items · "),
    (#"^(\d+) 个有90天前记录 · (\d+) 个时间未知$"#, "$1 with a record older than 90 days · $2 with no date"),
    (#"^已识别占用 至少 (.+)$"#, "Identified at least $1"),
    (#"^已识别占用 (.+)$"#, "Identified $1"),
    (#"^已检查 (\d+) 处 · (.+)$"#, "Checked $1 locations · $2"),
    (#"^扫描中 · (\d+) 处$"#, "Scanning · $1 locations"),
    (#"^范围与遗漏 · (\d+)$"#, "Scope and gaps · $1"),
    (#"^可用 (.+) / (.+)$"#, "$1 free / $2"),
    (#"^已选 (\d+) 项 · (.+)$"#, "$1 selected · $2"),
    (#"^有 (\d+) 处读取遗漏，仅列出本次可处理项目。$"#, "$1 read gaps. Only items that can be processed this time are listed."),
    (#"^(\d+) 项 · (.+)$"#, "$1 items · $2"),
    (#"^移入废纸篓（记录值）：(.+)$"#, "Moved to Trash (recorded): $1"),
    (#"^可用空间观测：(.+) → (.+)（可能受其他活动影响）$"#, "Free space observed: $1 → $2 (other activity may affect this)"),
    (#"^可清缓存 · (\d+) 项$"#, "Removable cache · $1 items"),
    (#"^已选 (\d+) 项$"#, "$1 selected"),
    (#"^SMC 实测 CPU 探头平均温度；本次读取 (\d+)/(\d+) 个已映射探头。\* 表示部分读数；每 2 秒更新。探头数量不等于 CPU 核数。$"#, "Average of the SMC CPU sensors. Read $1/$2 mapped sensors. * means a partial reading. Updates every 2 seconds. Sensor count is not the number of CPU cores."),
    (#"^ · 已检查 (\d+) 个目录项$"#, " · $1 directory entries checked"),
    (#"^ · 观测到启动 (\d+) 次$"#, " · $1 launches observed"),
    (#"^ · (\d+) 项$"#, " · $1 items"),
    (#"^(\d+) 个已识别应用$"#, "$1 identified apps"),
    (#"^(\d+) 个扫描结果$"#, "$1 scan results"),
    (#"^(\d+) 个应用$"#, "$1 apps"),
    (#"^显示 (\d+) 项$"#, "Showing $1"),
    (#"^读取遗漏 · (\d+)$"#, "Read gaps · $1"),
    (#"^(\d+) 项$"#, "$1 items"),
    (#"^(\d+)次$"#, "$1 times"),
    (#"^(\d+) 次$"#, "$1 times"),
    (#"^(\d+)分钟$"#, "$1 min"),
    (#"^(\d+)小时(\d+)分$"#, "$1 h $2 min"),
    (#"^(\d+)天 (\d+)小时$"#, "$1 d $2 h"),
    (#"^(\d+)小时 (\d+)分钟$"#, "$1 h $2 min"),
    (#"^(\d+) 核 · 最近 1 分钟$"#, "$1 cores · last 1 min"),
    (#"^(\d+) 核$"#, "$1 cores"),
    (#"^风扇 (\d+)：$"#, "Fan $1: "),
    (#"^已采样 (\d+) 秒 / 1 分钟$"#, "Sampled $1 s / 1 min"),
    (#"^按内存占用降序排列$"#, "Sorted by memory, largest first"),
    (#"^按CPU占用降序排列$"#, "Sorted by CPU, largest first"),
    (#"^按Memory占用降序排列$"#, "Sorted by memory, largest first"),
    (#"^内存最近一分钟实际采样趋势$"#, "Memory, actual samples from the last minute"),
    (#"^CPU最近一分钟实际采样趋势$"#, "CPU, actual samples from the last minute"),
    (#"^Memory最近一分钟实际采样趋势$"#, "Memory, actual samples from the last minute"),
    (#"^收起 (.+) 的说明与位置$"#, "Collapse details and location for $1"),
    (#"^展开 (.+) 的说明与位置$"#, "Expand details and location for $1"),
    (#"^收起 (.+)$"#, "Collapse $1"),
    (#"^展开 (.+)$"#, "Expand $1"),
    (#"^在 Finder 中显示 (.+)$"#, "Show $1 in Finder"),
    (#"^选择 (.+)$"#, "Select $1"),
    (#"^(.+) · 开发版$"#, "$1 · Development"),
    (#"^卸载后复扫 · (.+)$"#, "Rescan after uninstall · $1"),
    (#"^清理残留 · (.+)$"#, "Clean leftovers · $1"),
    (#"^系统缓存 · (.+)$"#, "System cache · $1"),
    (#"^其他已安装版本关联：(.+)$"#, "Also used by other installed versions: $1"),
    (#"^正在检查 (.+) 与关联文件…$"#, "Checking $1 and related files…"),
    (#"^正在检查 (.+)$"#, "Checking $1"),
    (#"^正在扫描 (.+) · 已检查 (\d+) 个目录项$"#, "Scanning $1 · $2 directory entries checked"),
    (#"^正在扫描 (.+)$"#, "Scanning $1"),
    (#"^清理记录未能完整读取：(.+)$"#, "Could not fully read cleanup history: $1"),
    (#"^使用记录无法读取，统计已暂停：(.+)$"#, "Could not read usage history. Tracking is paused: $1"),
    (#"^使用记录未能保存，统计已暂停：(.+)$"#, "Could not save usage history. Tracking is paused: $1"),
    (#"^请先退出相关应用或任务：(.+)$"#, "Quit the related app or task first: $1"),
    (#"^跳过云端项目或应用包：(.+)$"#, "Skipped a cloud item or app bundle: $1"),
    (#"^应用身份未知：(.+)$"#, "Unknown app identity: $1"),
    (#"^无法完整读取：(.+)$"#, "Could not read completely: $1"),
    (#"^跳过符号链接路径：(.+)$"#, "Skipped a symbolic link: $1"),
    (#"^扫描后内容发生变化，请重新扫描：(.+)$"#, "Contents changed after the scan. Scan again: $1"),
    (#"^不在允许处理的范围：(.+)$"#, "Outside the allowed scope: $1"),
    (#"^操作记录写入失败，部分文件可能已经移动。请先核对原位置与废纸篓，再重新扫描。(.+)$"#, "Could not write the operation record. Some files may already have moved. Check the original location and the Trash, then scan again. $1"),
    (#"^无法读取 (.+)$"#, "Cannot read $1"),
    (#"^相关应用或命令行任务正在运行：(.+)$"#, "A related app or command-line task is running: $1"),
    (#"^文件已移回原位置，但恢复记录未写回。(.+)$"#, "The file was moved back, but the restore record was not saved. $1"),
    (#"^无法检查路径：(.+)$"#, "Cannot inspect path: $1"),
    (#"^读取不完整，仅显示已测量部分：(.+)$"#, "Incomplete read, showing only the measured part: $1"),
    (#"^(.+) 的系统接口流量，按约两秒的实际间隔计算；含局域网流量。$"#, "Traffic on $1, measured about every two seconds, including local network traffic."),
    (#"^自(.+)起积累。$"#, "Recording since $1.")
]

    private static let patterns: [(NSRegularExpression, String)] = {
        patternPairs.compactMap { pattern, template in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, template)
        }.sorted { $0.0.pattern.count > $1.0.pattern.count }
    }()

    private static func rewrite(_ source: String) -> String? {
        let range = NSRange(source.startIndex..., in: source)
        for (regex, template) in patterns {
            guard let match = regex.firstMatch(in: source, range: range), match.range == range else { continue }
            return regex.replacementString(for: match, in: source, offset: 0, template: template)
        }
        return nil
    }

    private static let json = #"""
{" · 保留，不计入本体占比":" · kept separate, not included in app size"," · 实际占用":" · actual size"," · 缺失记录不代表没有使用":" · a missing record does not mean it was unused"," 与关联文件…":" and related files…","0分钟":"0 min","100% 表示占满一个 CPU 核；多核合计可超过 100%。":"100% means one full CPU core; the total across cores can exceed 100%.","AI 工具":"AI Tools","AI 工具临时文件":"AI tool temporary files","AI 工具空间":"AI tool space","CPU 温度暂不可用：当前芯片未适配或传感器读取失败。":"CPU temperature is unavailable: this chip is not mapped, or the sensor could not be read.","Electron 可重建缓存；清理后可能需要重新下载或编译。支持数据根目录不删除。":"Electron caches can be rebuilt; cleanup may require a new download or compile. The support-data root is not deleted.","Git 项目内的文件受保护，仅供查看。":"Files inside a Git project are protected and view-only.","SMC 实测，只读转速；按传感器编号排列，未推断左右位置。\n":"Measured from SMC, read-only; ordered by sensor number, with no left/right guess.\n","SMC 风扇转速读取不可用；未请求提权或控制风扇。":"SMC fan speed is unavailable. No privilege request or fan control was made.","\n0 RPM 是有效停转读数，— 表示读取失败。":"\n0 RPM is a valid stopped reading. — means the read failed.","\n读取不完整，容量为已测量部分":"\nIncomplete read; size is only the measured part","上一级":"Up","上次扫描未完成":"Last scan did not finish","上次看板读取失败，请重新扫描。":"Could not read the last overview. Scan again.","下载":"Downloads","不可用":"Unavailable","不支持的使用记录版本":"Unsupported usage-history version","不足1分钟":"Under 1 min","个人数据 · 保留":"Personal data · keep","临时文件":"Temporary files","临时目录可能被正在运行的任务使用；退出 Codex 后再处理。":"A running task may be using the temporary directory. Quit Codex before cleaning it.","主程序":"App bundle","云端文件不自动下载预览":"Cloud files are not downloaded for preview","仅处理本次重新扫描并勾选的缓存；正式版、共用目录和个人数据保持保护。":"Only cache rechecked and selected this time is processed. Release builds, shared folders, and personal data stay protected.","仅展示已识别的关联文件；部分应用需要专用卸载器。":"Only recognized related files are shown. Some apps need their own uninstaller.","仅扫描支持的明确路径。会话、生成内容和配置不会进入清理清单，未识别的格式保持不动。":"Only known paths are scanned. Sessions, generated content, and settings are not cleanup candidates, and unrecognized formats are left alone.","仅本机保存，从开启后积累。空闲60秒、锁屏、睡眠时暂停；不读取窗口内容或按键。":"Stored only on this Mac, starting when you turn it on. Pauses after 60 seconds idle, on lock, and during sleep. Window contents and keystrokes are not read.","仅查看文件元数据；可通过 Finder 核对内容。":"Only file metadata is shown. Check the contents in Finder.","仅移除应用本体，个人数据默认保留。":"Only the app bundle is removed. Personal data is kept by default.","仅统计可确认的前台活跃区间；— 表示没有可用观测。":"Only confirmed foreground time is counted. — means there is no usable observation.","仅统计文件元数据，不读取配置正文。":"Only file metadata is counted. Configuration contents are not read.","从 Finder 拖入，核对清单后移入废纸篓。个人数据默认保留。":"Drag in from Finder, review the list, then move it to the Trash. Personal data is kept by default.","从一个常用文件夹开始":"Start with a folder you use","从一次小范围扫描开始":"Start with a small scan","从开启后记录前台切入次数和活跃时长，仅本机保存；不回溯历史。":"After you turn it on, foreground switches and active time are recorded on this Mac only. History is not backfilled.","以下项目将移入废纸篓。空间不会因此立即释放；不会永久删除，也不会自动清空废纸篓。":"These items will be moved to the Trash. Space is not freed immediately. Nothing is permanently deleted, and the Trash is not emptied.","以太网":"Ethernet","体积大不代表可以删除，请先预览并确认用途。":"A large size does not mean it should be deleted. Preview it and confirm what it is.","你可以随时停止。尚未完整扫描的结果不会用于清理。":"You can stop at any time. Incomplete results are not used for cleanup.","使用情况":"Usage","使用次数 · 少到多":"Use count · fewest first","使用电池":"On battery","使用记录内容无效":"Usage history is invalid","保留数据":"Data to keep","保留的数据":"Kept data","修改日期":"Date modified","修改最新":"Newest first","修改最早":"Oldest first","候选占用":"Candidate size","值得检查":"Worth checking","偏好设置":"Preferences","停止":"Stop","停止扫描":"Stop Scan","全部大小 · 实际占用":"All sizes · actual usage","全部类型":"All types","关窗后驻留菜单栏，完全退出后停止记录。":"Closing the window leaves it in the menu bar. Usage tracking stops only when you quit.","关联个人数据 ":"Related personal data ","关联应用不在安装范围":"The related app is outside the installed-app scope","关联应用身份发生变化":"The related app identity changed","其他":"Other","其他已安装版本也声明此缓存标识，保留。":"Another installed version claims this cache identifier. Kept.","其他已安装版本关联：":"Also used by other installed versions:","其他文件夹…":"Other Folder…","其他清理方式":"Other cleanup","其他版本的数据 · 保留":"Another version’s data · keep","其他类别":"Other categories","内存":"Memory","内存为系统归属内存合计；未关联的辅助进程不计入。≥ 表示部分读数；— 表示尚无读数。CPU 多核合计可超过100%。":"Memory is the system’s attributed total. Unlinked helper processes are not included. ≥ means a partial reading. — means no reading yet. CPU across cores can exceed 100%.","准备预览…":"Preparing preview…","凭据与未识别数据库不读取正文、不作为候选。这里仅统计规则命中的部分，不是工具总占用。":"Credentials and unrecognized databases are not read or listed. This is only the portion matched by the rules, not the tool’s total size.","分清临时文件与工作内容":"Separate temporary files from work","分类 / 数量":"Category / count","分类容量只包含已识别应用本体；比例以已测部分的合计为分母。关联个人数据单独保留。":"Category size includes only recognized app bundles. Percentages use the measured total as the denominator. Related personal data is kept separate.","分类：":"Category: ","切入前台的次数，不等同于进程启动次数；— 表示没有可用观测。":"Times it came to the foreground, not process launches. — means there is no usable observation.","创作影音":"Creative","前台切入 · 30天":"Foreground · 30 days","前台时长 · 短到长":"Foreground time · shortest first","勾选框用于加入处理清单":"The checkbox adds an item to the cleanup list","占用":"Size","占用大不代表应该删除 · 先查看，再决定":"Large size is not a reason to delete · look first","卸载后复扫 · ":"Rescan after uninstall · ","卸载后复扫 · 只读验证":"Rescan after uninstall · read-only check","压力偏高":"Pressure elevated","压力很高":"Pressure high","压力未知":"Pressure unknown","压力正常":"Pressure normal","压缩与安装包":"Archives & installers","原位置已有文件，恢复不会覆盖它":"A file is already at the original location. Restore will not overwrite it.","原位置已重新安装应用，请从应用页重新扫描":"An app is installed at the original location again. Scan it from Apps.","取消":"Cancel","受保护":"Protected","受保护，仅供查看":"Protected, view only","可处理":"Can process","可清缓存":"Removable cache","可用 ":"Free ","可用快速预览或 Finder 查看":"Use Quick Look or Finder","可用空间占总容量的比例":"Free space as a share of capacity","可用空间观测未知":"Free-space reading unknown","可能含个人偏好，仅查看。":"May contain personal preferences. View only.","可能含工作内容，仅查看。":"May contain work. View only.","可能尚未使用这个工具，或当前版本使用了其他路径。不能据此判断工具总占用为零。":"This tool may be unused, or this version stores data elsewhere. That does not mean its total size is zero.","合成样本":"Sample data","同系列版本可能共用，保留：":"Versions in the same family may share this. Kept:","名称":"Name","名称线索不足以确认独占归属，保留并等待核对。":"The name is not enough to prove exclusive ownership. Kept for review.","含关联占用":"Including related data","含已关联子进程":"Including linked subprocesses","启动磁盘":"Startup disk","图片":"Images","在 Finder 中显示":"Show in Finder","基于最近一次扫描，供你判断":"From the latest scan, for you to judge","处理完成后可退出":"You can quit after the current action finishes","复扫并清理残留":"Rescan and clean leftovers","复扫未完成，仅显示部分结果":"Rescan did not finish. Showing a partial result.","复用本次启动内的扫描快照；需要最新结果时点击重新扫描。处理前仍会重新核对文件身份。":"Reuses the scan from this launch. Scan again for a fresh result. File identity is checked again before anything is moved.","多网络":"Multiple networks","大小":"Size","大小不代表可删除 · 修改时间不代表使用时间":"Size is not a reason to delete · modified time is not last used","大小优先":"Largest first","大文件":"Large Files","大文件最小体积":"Large-file minimum","始终显示 AI 工具入口":"Always show AI Tools","完成":"Done","对话与历史":"Chats and history","对话与工作历史，仅查看。":"Chats and work history. View only.","尚未完整读取":"Not fully read","尚未扫描分类占用":"Category sizes have not been scanned","尚未永久删除，空间可能没有立即释放。":"Not permanently deleted. Space may not be freed yet.","尚未选择扫描范围":"No scan scope selected","工具":"Tools","已停止检查，未准备卸载清单。":"Check stopped. No uninstall list was prepared.","已展开":"Expanded","已恢复":"Restored","已收起":"Collapsed","已根据原卸载记录重新核对。只勾选你决定清理的缓存，下一步仍需确认精确路径。":"Rechecked against the original uninstall record. Select only the cache you want to clean. Exact paths are confirmed next.","已测占比":"Measured","已知缓存路径，可能含离线资源。请查看内容并退出相关应用，处理后可能需要重新下载。":"A known cache path. It may contain offline files. Review it and quit the app. You may need to download them again.","已移入废纸篓":"Moved to Trash","已移动，待核实":"Moved, needs verification","已移回原位置。":"Moved back to the original location.","已识别应用，松手后检查卸载清单。":"App recognized. Release to review the uninstall list.","已识别项目":"Recognized items","已运行 ":"Up ","已连接电源":"Power connected","已选应用本体与可处理的缓存、日志；个人数据保留。":"The app bundle and removable cache and logs are selected. Personal data is kept.","常用范围查找大文件；隐藏文件夹按目录占用逐层查看。":"Search usual locations for large files. Hidden folders are browsed by folder size.","应用":"Apps","应用信息":"App info","应用容器可能含个人数据，仅查看。":"The app container may contain personal data. View only.","应用排序":"Sort apps","应用支持数据可能包含登录状态、数据库与工作内容，始终保留。":"Application support data can contain login state, databases, and work. Always kept.","应用日志":"App logs","应用本体":"App bundle","应用本体占用":"App bundle size","应用空间分布":"Where app space goes","应用缓存":"App cache","应用读数已过期，正在重新采样…":"App readings expired. Sampling again…","应用身份摘要缺失":"App identity summary is missing","废纸篓中的应用已变化，无法确认残留归属":"The app in the Trash has changed. Leftover ownership cannot be confirmed.","废纸篓中的应用身份已变化，无法确认残留归属":"The app identity in the Trash has changed. Leftover ownership cannot be confirmed.","废纸篓未返回目标位置":"The Trash did not return a destination","开发工具":"Developer","开启后开始积累。":"Recording starts after you turn it on.","开始扫描":"Start Scan","归属待确认 · 保留":"Ownership unconfirmed · keep","归档会话":"Archived sessions","归档会话仍是工作内容，仅查看。":"Archived sessions are still work. View only.","当前容量尚未完整测量。":"The current size is not fully measured.","当前用户系统缓存目录中的精确应用/包内 helper 标识；退出对应进程后可重建。":"An exact app or bundled helper identifier in the current user’s system cache. It can be rebuilt after that process quits.","当前筛选下没有文件":"No files match this filter","当前规则范围内没有候选项目":"No candidates in the current rules","影片":"Movies","待处理":"Pending","待扫描":"Not scanned","待测量":"Not measured","快捷卸载":"Quick uninstall","快速预览":"Quick Look","恢复":"Restore","所选文件夹":"Selected folder","所选目录":"Selected folder","打开 Moon Clean":"Open Moon Clean","执行前会重新核对内容。正在运行、内容变化或权限不足的项目将跳过。":"Contents are checked again before moving. Running items, changed items, and items without permission are skipped.","扫描":"Scan","扫描中":"Scanning","扫描于":"Scanned","扫描于 ":"Scanned ","扫描仅读取元数据，不上传报告或自动删除。权限不足会保留说明；完整磁盘访问可按需授权。":"Scanning reads metadata only. Reports are not uploaded and nothing is deleted automatically. Missing permission is explained. Full Disk Access can be granted when you want it.","扫描后显示真实容量与比例，未测量不会当作零。":"Real sizes and ratios appear after a scan. Unmeasured space is not treated as zero.","扫描后查看":"Shown after a scan","扫描后结合可靠使用记录查看":"Review after a scan, together with reliable usage","扫描完成":"Scan finished","扫描工具":"Scan tools","扫描已停止":"Scan stopped","扫描应用":"Scan Apps","扫描应用本体与已识别的关联文件，个人数据仅供查看。":"Scans app bundles and recognized related files. Personal data is view-only.","扫描当前页面":"Scan This Page","扫描未完成":"Scan incomplete","扫描空间":"Scan space","扫描范围与遗漏":"Scope and gaps","扫描范围内的阶段结果，不代表全盘无残留":"A partial result for the scanned scope. It does not mean the whole disk is clean.","拖入应用，快捷卸载":"Drop an app to uninstall","按 Applications 直属应用的实际标识，检查当前用户的精确缓存与日志路径；大文件页只扫描所选文件夹。不会跟随符号链接，不扫描整个系统或读取会话正文。":"Uses the real identity of apps directly in Applications and checks that user’s exact cache and log paths. Large Files scans only the selected folder. Symbolic links are not followed, the whole system is not scanned, and session contents are not read.","按占用排序":"Sort by size","按名称排序":"Sort by name","按实际占用排序 · 隐藏内容仅供查看":"Sorted by actual size · hidden contents are view-only","按已安装应用识别缓存与日志，同时检查 AI 工具目录。只读取元数据，不会自动选择或删除文件。":"Finds cache and logs from installed apps, and checks AI tool folders. Only metadata is read. Nothing is selected or deleted automatically.","排序":"Sort","接收拖入内容超时，请重新拖入应用。":"The drop timed out. Drag the app in again.","搜索应用":"Search apps","搜索文件名":"Search file names","搜索文件夹或文件":"Search folders or files","操作中断时请核对原路径与废纸篓。":"If an action is interrupted, check the original path and the Trash.","收起说明":"Hide details","效率办公":"Productivity","数据根目录占用包含其下缓存，二者不重复相加；保留与其他版本关联的数据不能选择。":"The data root includes cache beneath it, so the two are not added twice. Data linked to other versions cannot be selected.","整个概览页面都可接收一个已安装应用的拖拽。":"The whole Overview page accepts one installed app.","文件 · 自行判断":"File · you decide","文件不在所选文件夹内。":"The file is outside the selected folder.","文件名":"File name","文件夹与文件":"Folders and files","文件夹可逐层查看，也可在 Finder 打开":"Open a folder level by level, or in Finder","文件已发生变动，请重新扫描看板。":"Files changed. Scan the overview again.","文件类型":"File type","文件统计完成":"File count finished","文件预览缩略图":"File preview thumbnail","文档":"Documents","文稿":"Documents","无法扫描所选文件夹":"Cannot scan the selected folder","无法检查路径：":"Cannot inspect path:","无法检查运行进程，请稍后重试；尚未移除文件。":"Could not check running processes. Try again. No files were removed.","无法读取拖入的应用，请从 Finder 的应用程序文件夹重新拖入。":"Could not read the dropped app. Drag it again from the Applications folder in Finder.","无风扇":"No fan","日志":"Logs","旧看板作废记录失败，下次启动请重新扫描。":"Could not invalidate the old overview. Scan again on the next launch.","时长":"Time","显示全部":"Show all","暂无读数":"No reading","暂时无法读取应用进程":"App processes cannot be read right now","更新看板":"Refresh Overview","最小大小":"Minimum size","最近 1 分钟":"Last 1 min","最近使用":"Last used","最近使用 · 最久优先":"Last used · oldest first","未分类":"Uncategorized","未发现支持的目录":"No supported folder found","未处理":"Not processed","未完成":"Incomplete","未完成 · ":"Incomplete · ","未检测到电池":"No battery detected","未知":"Unknown","未观测":"Not observed","未识别到可采样的应用":"No apps available to sample","未读全":"Incomplete","未读到":"Not read","未读到单个应用，请从 Finder 重新拖入。":"Did not receive a single app. Drag it from Finder again.","未连接":"Not connected","未选择项目":"Nothing selected","本地清理记录":"Local cleanup history","本机只读":"This Mac, read-only","本机统计":"On-device stats","本机观测":"Observed on this Mac","本次复扫未完成，请重新扫描后处理。":"This rescan did not finish. Scan again before cleaning.","本次扫描已停止，请完成重新扫描后再处理。":"This scan was stopped. Finish a new scan before cleaning.","本次未发现可安全选择的缓存；保留的数据不会自动移除。":"No cache can be safely selected this time. Kept data is not removed.","本次未识别到相关项目":"No related items were recognized","本次结果已显示，但看板保存失败。":"The result is shown, but the overview could not be saved.","本次范围内未发现关联文件。没有自动清理其他数据。":"No related files were found in this scope. Nothing else was cleaned.","本次规则范围内未记录读取错误。这不代表已扫描全盘。":"No read errors were recorded in this rule set. The whole disk was not scanned.","权限与本地数据":"Permission and local data","松手以分析应用":"Release to inspect the app","查找大文件":"Find large files","查看":"Show","查看内容":"Show contents","查看卸载清单":"Review uninstall list","查看处理清单":"Review cleanup list","查看已安装的应用":"See installed apps","查看应用与关联文件":"See the app and related files","查看应用位置与标识":"See the app location and identity","查看清理清单":"Review cleanup list","查看系统状态；卸载应用请拖入主窗口的清理页":"System status. To uninstall an app, drop it on Clean in the main window.","查看说明与文件位置":"Show the note and file location","核对快捷卸载清单":"Review the quick-uninstall list","核对残留清理清单":"Review the leftover list","核对清单":"Review list","核对清理清单":"Review cleanup list","桌面":"Desktop","检测到隧道接口（可能是 VPN 或代理），已排除以免重复累计。":"A tunnel interface was detected, possibly a VPN or proxy, and excluded so it is not counted twice.","概览":"Overview","次数":"Count","正在停止，保留已读取的部分结果…":"Stopping. Keeping the partial result…","正在停止，保留部分结果…":"Stopping. Keeping a partial result…","正在充电":"Charging","正在处理":"Working","正在处理文件，请完成后再拖入。":"Files are being processed. Drop the app after that finishes.","正在扫描":"Scanning","正在扫描，请等待完成或先点停止。":"A scan is running. Wait for it to finish, or stop it first.","正在接收拖入的应用…":"Receiving the dropped app…","正在核对并处理，记录将保存在本机…":"Checking and moving items. The record stays on this Mac…","正在检查 ":"Checking ","正在检查应用与后台任务…":"Checking the app and background tasks…","正在测量应用占用与缓存…":"Measuring app size and cache…","正在统计文件元数据，较大目录可能需要一些时间…":"Reading file metadata. A large folder can take a while…","正在记录":"Recording","正在读取应用与精确关联文件…":"Reading apps and exact related files…","正在读取文件元数据…":"Reading file metadata…","正在读取，结果将陆续显示":"Reading. Results will appear as they come in.","正在采样应用…":"Sampling apps…","此应用的缓存，可能包含离线资源。先查看内容并退出应用，处理后可能需要重新下载。":"Cache for this app. It may contain offline files. Review it and quit the app. You may need to download them again.","此应用的诊断日志。处理后将不再保留对应记录。":"Diagnostic logs for this app. Those records will not be kept.","此文件暂无缩略图":"No thumbnail for this file","此目录属于系统或整个人目录范围，仅供查看；请选择具体个人文件夹。":"This folder is the system or your whole home folder. It is view-only. Choose a specific personal folder.","此项无法验证恢复条件":"This item cannot be checked for restore","残留清理仅允许重新核对的缓存与日志":"Leftover cleanup only allows cache and logs that were rechecked","残留清理的应用证明不匹配":"The app proof for leftover cleanup does not match","沙盒数据":"Sandbox data","没有匹配的应用":"No matching app","没有可靠的最近使用记录":"No reliable last-used record","没有可验证的应用卸载记录":"No verifiable app uninstall record","没有已启用且分配地址的受支持物理接口。":"No supported physical interface is enabled and has an address.","活跃时长 · 30天":"Active time · 30 days","活跃页、系统锁定与压缩内存占物理内存比例；压力状态来自系统独立信号。":"Active, wired, and compressed memory as a share of physical memory. Pressure comes from a separate system signal.","清单为空或已过期，请重新扫描":"The list is empty or expired. Scan again.","清单存在重复或父子路径，需重新选择":"The list has duplicate or nested paths. Select again.","清理":"Clean","清理残留 · ":"Clean leftovers · ","清理缓存，保留工作记录":"Clean cache, keep work","清理记录":"History","清空搜索":"Clear search","温度 —":"Temp —","游戏":"Games","源码文件受保护，仅供查看。":"Source files are protected and view-only.","点击查看分类中的应用。":"Show the apps in this category.","点选文件查看预览":"Select a file to preview it","点选项目查看详情":"Select an item for details","父目录已含下方缓存，不重复相加。复扫不自动删除，也不生成可直接执行的清单。":"The parent folder already includes the cache below, so it is not added twice. A rescan does not delete anything or create a list you can run.","生成图片":"Generated images","生成的图片属于工作内容，仅查看。":"Generated images are work. View only.","电池":"Battery","目录占用包含内部文件；隐藏目录可能保存模型、配置、凭据和工作内容。":"Folder size includes the files inside. A hidden folder may hold models, settings, credentials, and work.","相同应用标识仍有其他安装，关联数据保留。":"Another installation uses the same app identity. Related data is kept.","看板快照版本不支持":"This overview snapshot version is not supported","知道了":"OK","确认后移入废纸篓":"Move to Trash after confirmation","磁盘可用":"Disk free","磁盘读数不可用":"Disk reading unavailable","示例应用":"Sample app","社交":"Social","移入废纸篓":"Move to Trash","移动结果未能核实，请检查废纸篓":"The move could not be verified. Check the Trash.","空闲状态不可读取，时长暂停":"Idle state cannot be read. Timing is paused.","空闲超过60秒、锁屏、屏幕或系统睡眠时暂停。关闭主窗口后仍可记录，完全退出后无法记录。":"Pauses after 60 seconds idle, when locked, and when the display or system sleeps. It can keep recording after the window closes, and stops when you quit.","空闲超过60秒，已暂停":"Idle for more than 60 seconds. Paused.","空间未知":"Size unknown","窗口恢复状态可能包含未保存内容，保留。":"Saved window state may contain unsaved work. Kept.","管理应用":"Manage apps","系统CPU整体利用率，趋势只显示实际采样。":"Overall system CPU use. The trend shows only real samples.","系统内存压力":"System memory pressure","系统工具":"Utilities","系统应用和 Moon Clean 自身不能通过拖拽卸载。":"System apps and Moon Clean cannot be uninstalled by dragging.","系统应用和Moon Clean不允许残留清理":"System apps and Moon Clean are not eligible for leftover cleanup","系统缓存 · ":"System cache · ","系统记录":"System records","系统隐私设置":"System Privacy Settings","统计未开启":"Tracking is off","继续扫描中…":"Scan continuing…","缓存":"Cache","缓存与日志":"Cache and logs","网络存储可能包含登录状态，保留。":"Network storage may contain login state. Kept.","网络接口读取不可用，未进行联网探测。":"Network interfaces could not be read. No connectivity check was made.","网络未知":"Network unknown","网页存储可能包含用户数据，保留。":"Web storage may contain user data. Kept.","自":"Since ","至少 ":"At least ","规则识别的候选文件磁盘占用，不等于保证可释放空间；仍需逐项选择和确认。":"The size of rule-matched candidates is not guaranteed free space. Each item still needs to be selected and confirmed.","视频":"Videos","记录":"History","记录不存在":"Record not found","记录仅保存在本机。恢复不会覆盖原位置已有文件；废纸篓被清空后无法通过此处恢复。":"History stays on this Mac. Restore does not overwrite a file already at the original location. After the Trash is emptied, it cannot be restored here.","记录失败，已暂停":"Could not record. Paused.","记录应用使用情况":"Record app usage","设置":"Settings","设置…":"Settings…","请从 Finder 一次拖入一个 .app 应用。":"Drag one .app from Finder.","请从 Finder 一次拖入一个已安装的应用。":"Drag one installed app from Finder.","请先关闭当前清单、设置或提示，再拖入应用。":"Close the current list, settings, or alert before dropping an app.","请拖入 /Applications 或用户 Applications 内的单个应用；不接受文件夹、快捷方式或磁盘映像中的应用。":"Drop a single app from /Applications or your Applications folder. Folders, shortcuts, and apps inside disk images are not accepted.","请选择用户目录下的隐藏文件夹。":"Choose a hidden folder in your home directory.","读取不完整或应用受保护，没有可处理项目。":"The read is incomplete or the app is protected. Nothing can be processed.","读取不完整，不能处理":"Incomplete read, cannot process","读取不完整，仅显示已测量部分，不能选择处理":"Incomplete read. Only the measured part is shown, and it cannot be selected.","读取不完整，仅显示已测量部分：":"Incomplete read, showing only the measured part:","调整选择":"Change Selection","调试日志":"Debug logs","调试日志；退出相关终端任务后再处理。":"Debug logs. Quit the related terminal task before cleaning them.","起积累。":" onward.","载入预览…":"Loading preview…","较久未使用的应用":"Apps unused for a while","运行日志":"Runtime logs","运行诊断日志，不包括会话历史；退出 Codex 后再处理。":"Runtime diagnostic logs, not session history. Quit Codex before cleaning them.","还没有处理记录。":"No cleanup history yet.","这不代表全盘没有可处理内容。你也可以在大文件页选择一个文件夹继续查看。":"This does not mean the whole disk has nothing to review. You can also choose a folder in Large Files.","退出 Moon Clean":"Quit Moon Clean","选择一个应用查看文件":"Select an app to see its files","选择一个应用，分析后核对卸载清单。":"Select an app, then review the uninstall list.","选择应用…":"Choose App…","选择文件夹后检查":"Shown after you choose a folder","选择范围，找出空间占用":"Choose a scope and see what uses space","选择需要分析的文件夹。仅读取元数据，跳过隐藏文件、应用包和云端文件。":"Choose a folder to analyze. Only metadata is read. Hidden files, app bundles, and cloud files are skipped.","部分计数器不可用，暂停显示速率。":"Some counters are unavailable. Rates are paused.","部分读数":"Partial readings","采样中":"Sampling","重新扫描":"Scan Again","锁屏或睡眠，已暂停":"Locked or asleep. Paused.","隐藏文件受保护。":"Hidden files are protected.","隐藏文件夹":"Hidden Folders","隐藏目录及其内容受保护，仅供查看。":"Hidden folders and their contents are protected and view-only.","隐藏目录可能包含配置、凭据和工作内容，不能直接删除":"A hidden folder may contain settings, credentials, and work. It cannot be deleted directly.","需要查看":"Needs review","音频":"Audio","项目":"Items","项目会话":"Project sessions","项目会话与历史，仅查看。":"Project sessions and history. View only.","风扇":"Fans","首次采样、接口切换、计数器重置或唤醒后显示 —；连接状态不代表互联网可达。":"— is shown on the first sample, an interface change, a counter reset, or wake. A connection does not mean the internet is reachable.","高占用应用":"High-usage apps","（已安装）":" (installed)","（运行中）":" (running)","开发版":"Development","语言":"Language","跟随系统":"Follow System","展开":"Expand","收起":"Collapse","其中有管理员安装的应用。确认后会要求输入开机密码，然后移入废纸篓。":"An administrator-owned app is included. After you confirm, macOS asks for your password, then moves it to the Trash.","已取消管理员授权，应用未移动。":"Administrator authorization was canceled. The app was not moved.","管理员授权失败，应用未移动。":"Administrator authorization failed. The app was not moved.","这个应用不能通过管理员授权移动。":"This app cannot be moved with administrator authorization.","应用身份未知，未请求管理员授权。":"The app identity is unknown. Administrator authorization was not requested.","Moon Clean 需要开机密码，才能把这个应用移入废纸篓。":"Moon Clean needs your password to move this app to the Trash.","执行前会重新核对内容。正在运行或内容变化的项目会跳过。属于管理员的应用会再要求输入开机密码。":"Contents are checked again before moving. Running or changed items are skipped. An administrator-owned app asks for your password."}
"""#
}

public func tr(_ source: String) -> String { L10n.text(source) }

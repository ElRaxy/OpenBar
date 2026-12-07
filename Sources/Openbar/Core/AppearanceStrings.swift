// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct AppearanceStrings {
    let label: String
    let system: String
    let light: String
    let dark: String
    let liquidGlass: String
    let design: String
    let classic: String
    let designCaption: String
    let designNeedsMacOS26: String
    let designAlwaysDark: String
}

extension FeatureStrings {
    static func appearance(_ language: AppLanguage) -> AppearanceStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        }
    }
}

extension AppearanceStrings {
    static let enUS = AppearanceStrings(
        label: "Appearance",
        system: "System",
        light: "Light",
        dark: "Dark",
        liquidGlass: "Liquid Glass",
        design: "Design",
        classic: "Classic",
        designCaption: "How the island and Openbar’s panels look. Liquid Glass lets the desktop show through, blurred and dimmed.",
        designNeedsMacOS26: "Liquid Glass needs macOS 26 or later.",
        designAlwaysDark: "Liquid Glass is always dark, so Openbar’s windows are dark too."
    )

    static let ptBR = AppearanceStrings(
        label: "Aparência",
        system: "Sistema",
        light: "Clara",
        dark: "Escura",
        liquidGlass: "Liquid Glass",
        design: "Design",
        classic: "Clássico",
        designCaption: "A aparência da ilha e dos painéis do Openbar. No Liquid Glass, a área de trabalho aparece por trás, desfocada e escurecida.",
        designNeedsMacOS26: "O Liquid Glass requer o macOS 26 ou posterior.",
        designAlwaysDark: "O Liquid Glass é sempre escuro, então as janelas do Openbar também ficam escuras."
    )

    static let tr = AppearanceStrings(
        label: "Görünüm",
        system: "Sistem",
        light: "Açık",
        dark: "Koyu",
        liquidGlass: "Liquid Glass",
        design: "Tasarım",
        classic: "Klasik",
        designCaption: "Adanın ve Openbar panellerinin görünümü. Liquid Glass’ta masaüstü bulanık ve karartılmış olarak arkadan görünür.",
        designNeedsMacOS26: "Liquid Glass için macOS 26 veya sonrası gerekir.",
        designAlwaysDark: "Liquid Glass her zaman koyudur, bu yüzden Openbar’ın pencereleri de koyu olur."
    )

    static let ru = AppearanceStrings(
        label: "Оформление",
        system: "Системное",
        light: "Светлое",
        dark: "Тёмное",
        liquidGlass: "Liquid Glass",
        design: "Стиль",
        classic: "Классический",
        designCaption: "Как выглядят остров и панели Openbar. В Liquid Glass рабочий стол просвечивает, размытый и затемнённый.",
        designNeedsMacOS26: "Для Liquid Glass нужна macOS 26 или новее.",
        designAlwaysDark: "Liquid Glass всегда тёмный, поэтому окна Openbar тоже тёмные."
    )

    static let es = AppearanceStrings(
        label: "Apariencia",
        system: "Sistema",
        light: "Clara",
        dark: "Oscura",
        liquidGlass: "Liquid Glass",
        design: "Diseño",
        classic: "Clásico",
        designCaption: "Cómo se ven la isla y los paneles de Openbar. Con Liquid Glass el escritorio se ve a través, desenfocado y atenuado.",
        designNeedsMacOS26: "Liquid Glass requiere macOS 26 o posterior.",
        designAlwaysDark: "Liquid Glass siempre es oscuro, así que las ventanas de Openbar también lo son."
    )

    static let sk = AppearanceStrings(
        label: "Vzhľad",
        system: "Systémový",
        light: "Svetlý",
        dark: "Tmavý",
        liquidGlass: "Liquid Glass",
        design: "Dizajn",
        classic: "Klasický",
        designCaption: "Ako vyzerá ostrov a panely Openbaru. Pri Liquid Glass presvitá plocha, rozmazaná a stmavená.",
        designNeedsMacOS26: "Liquid Glass vyžaduje macOS 26 alebo novší.",
        designAlwaysDark: "Liquid Glass je vždy tmavý, takže aj okná Openbaru sú tmavé."
    )

    static let de = AppearanceStrings(
        label: "Erscheinungsbild",
        system: "System",
        light: "Hell",
        dark: "Dunkel",
        liquidGlass: "Liquid Glass",
        design: "Design",
        classic: "Klassisch",
        designCaption: "So sehen die Insel und die Bereiche von Openbar aus. Bei Liquid Glass scheint der Schreibtisch durch, verschwommen und abgedunkelt.",
        designNeedsMacOS26: "Liquid Glass benötigt macOS 26 oder neuer.",
        designAlwaysDark: "Liquid Glass ist immer dunkel, daher sind auch die Fenster von Openbar dunkel."
    )

    static let fr = AppearanceStrings(
        label: "Apparence",
        system: "Système",
        light: "Clair",
        dark: "Sombre",
        liquidGlass: "Liquid Glass",
        design: "Style",
        classic: "Classique",
        designCaption: "L’aspect de l’île et des panneaux d’Openbar. Avec Liquid Glass, le bureau transparaît, flouté et assombri.",
        designNeedsMacOS26: "Liquid Glass nécessite macOS 26 ou une version ultérieure.",
        designAlwaysDark: "Liquid Glass est toujours sombre, les fenêtres d’Openbar le sont donc aussi."
    )

    static let it = AppearanceStrings(
        label: "Aspetto",
        system: "Sistema",
        light: "Chiaro",
        dark: "Scuro",
        liquidGlass: "Liquid Glass",
        design: "Stile",
        classic: "Classico",
        designCaption: "L’aspetto dell’isola e dei pannelli di Openbar. Con Liquid Glass la scrivania traspare, sfocata e scurita.",
        designNeedsMacOS26: "Liquid Glass richiede macOS 26 o versioni successive.",
        designAlwaysDark: "Liquid Glass è sempre scuro, quindi anche le finestre di Openbar sono scure."
    )

    static let ja = AppearanceStrings(
        label: "外観",
        system: "システム",
        light: "ライト",
        dark: "ダーク",
        liquidGlass: "Liquid Glass",
        design: "デザイン",
        classic: "クラシック",
        designCaption: "アイランドと Openbar のパネルの見た目です。Liquid Glass ではデスクトップがぼかされ、暗く透けて見えます。",
        designNeedsMacOS26: "Liquid Glass には macOS 26 以降が必要です。",
        designAlwaysDark: "Liquid Glass は常にダークなので、Openbar のウインドウもダークになります。"
    )

    static let ko = AppearanceStrings(
        label: "외관",
        system: "시스템",
        light: "밝게",
        dark: "어둡게",
        liquidGlass: "Liquid Glass",
        design: "디자인",
        classic: "클래식",
        designCaption: "아일랜드와 Openbar 패널의 모양입니다. Liquid Glass에서는 데스크탑이 흐리고 어둡게 비쳐 보입니다.",
        designNeedsMacOS26: "Liquid Glass를 사용하려면 macOS 26 이상이 필요합니다.",
        designAlwaysDark: "Liquid Glass는 항상 어두우므로 Openbar의 윈도우도 어둡게 표시됩니다."
    )

    static let zhHans = AppearanceStrings(
        label: "外观",
        system: "跟随系统",
        light: "浅色",
        dark: "深色",
        liquidGlass: "Liquid Glass",
        design: "设计",
        classic: "经典",
        designCaption: "岛屿和 Openbar 面板的外观。选择 Liquid Glass 时，桌面会模糊、变暗地透出来。",
        designNeedsMacOS26: "Liquid Glass 需要 macOS 26 或更高版本。",
        designAlwaysDark: "Liquid Glass 始终为深色，因此 Openbar 的窗口也是深色。"
    )

    static let zhTW = AppearanceStrings(
        label: "外觀",
        system: "跟隨系統",
        light: "淺色",
        dark: "深色",
        liquidGlass: "Liquid Glass",
        design: "設計",
        classic: "經典",
        designCaption: "動態島與 Openbar 面板的外觀。選擇 Liquid Glass 時，桌面會以模糊、變暗的方式透出。",
        designNeedsMacOS26: "Liquid Glass 需要 macOS 26 或以上版本。",
        designAlwaysDark: "Liquid Glass 一律為深色，因此 Openbar 的視窗也是深色。"
    )

    static let zhHK = AppearanceStrings(
        label: "外觀",
        system: "跟隨系統",
        light: "淺色",
        dark: "深色",
        liquidGlass: "Liquid Glass",
        design: "設計",
        classic: "經典",
        designCaption: "動態島與 Openbar 面板的外觀。選擇 Liquid Glass 時，桌面會以模糊、變暗的方式透出。",
        designNeedsMacOS26: "Liquid Glass 需要 macOS 26 或以上版本。",
        designAlwaysDark: "Liquid Glass 一律為深色，因此 Openbar 的視窗也是深色。"
    )
    static let uk = AppearanceStrings(
        label: "Вигляд",
        system: "Система",
        light: "Світлий",
        dark: "Темний",
        liquidGlass: "Liquid Glass",
        design: "Стиль",
        classic: "Класичний",
        designCaption: "Як виглядають острів і панелі Openbar. У Liquid Glass робочий стіл просвічує, розмитий і затемнений.",
        designNeedsMacOS26: "Для Liquid Glass потрібна macOS 26 або новіша.",
        designAlwaysDark: "Liquid Glass завжди темний, тому вікна Openbar теж темні."
    )
}

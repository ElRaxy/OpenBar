// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The music page's agenda column: the next event, its call and the timer.
struct NotchMusicAgendaStrings {
    let join: String
    /// The join button's help, with the call's app in place of %@.
    let joinIn: String
    /// Before an event: "in 14 min", the wait in place of %@.
    let startsIn: String
    /// While an event is under way, what is left in place of %@.
    let endsIn: String
    let now: String
    let free: String
    /// Below "Nothing else today".
    let freeDetail: String
    let askCalendar: String
    let deniedCalendar: String
    let allow: String
    let openSettings: String
    let pause: String
    /// Under the number in an event's ring.
    let minutesUnit: String
    let hoursUnit: String
}

extension FeatureStrings {
    static func notchMusicAgenda(_ language: AppLanguage) -> NotchMusicAgendaStrings {
        switch language {
        case .enUS: return NotchMusicAgendaStrings(
            join: "Join",
            joinIn: "Join on %@",
            startsIn: "in %@",
            endsIn: "ends in %@",
            now: "Now",
            free: "Nothing else today",
            freeDetail: "The rest of the day is free",
            askCalendar: "Allow Calendar to see your next meeting.",
            deniedCalendar: "Turn on Calendar in Settings to see your next meeting.",
            allow: "Allow",
            openSettings: "Open Settings",
            pause: "Pause",
            minutesUnit: "min",
            hoursUnit: "h")
        case .ptBR: return NotchMusicAgendaStrings(
            join: "Entrar",
            joinIn: "Entrar no %@",
            startsIn: "em %@",
            endsIn: "termina em %@",
            now: "Agora",
            free: "Nada mais hoje",
            freeDetail: "O resto do dia está livre",
            askCalendar: "Permita o Calendário para ver sua próxima reunião.",
            deniedCalendar: "Ative o Calendário em Ajustes para ver sua próxima reunião.",
            allow: "Permitir",
            openSettings: "Abrir Ajustes",
            pause: "Pausar",
            minutesUnit: "min",
            hoursUnit: "h")
        case .es: return NotchMusicAgendaStrings(
            join: "Unirse",
            joinIn: "Unirse en %@",
            startsIn: "en %@",
            endsIn: "acaba en %@",
            now: "Ahora",
            free: "Nada más hoy",
            freeDetail: "Tienes el resto del día libre",
            askCalendar: "Permite el calendario para ver tu próxima reunión.",
            deniedCalendar: "Activa el calendario en Ajustes para ver tu próxima reunión.",
            allow: "Permitir",
            openSettings: "Abrir Ajustes",
            pause: "Pausar",
            minutesUnit: "min",
            hoursUnit: "h")
        case .sk: return NotchMusicAgendaStrings(
            join: "Pripojiť sa",
            joinIn: "Pripojiť sa cez %@",
            startsIn: "o %@",
            endsIn: "končí o %@",
            now: "Teraz",
            free: "Dnes už nič",
            freeDetail: "Zvyšok dňa máte voľný",
            askCalendar: "Povoľte Kalendár, aby ste videli najbližšiu schôdzku.",
            deniedCalendar: "Zapnite Kalendár v Nastaveniach, aby ste videli najbližšiu schôdzku.",
            allow: "Povoliť",
            openSettings: "Otvoriť Nastavenia",
            pause: "Pozastaviť",
            minutesUnit: "min",
            hoursUnit: "h")
        case .de: return NotchMusicAgendaStrings(
            join: "Beitreten",
            joinIn: "Über %@ beitreten",
            startsIn: "in %@",
            endsIn: "endet in %@",
            now: "Jetzt",
            free: "Heute nichts mehr",
            freeDetail: "Der Rest des Tages ist frei",
            askCalendar: "Erlaube den Kalender, um dein nächstes Meeting zu sehen.",
            deniedCalendar: "Aktiviere den Kalender in den Einstellungen, um dein nächstes Meeting zu sehen.",
            allow: "Erlauben",
            openSettings: "Einstellungen öffnen",
            pause: "Pausieren",
            minutesUnit: "Min.",
            hoursUnit: "Std.")
        case .fr: return NotchMusicAgendaStrings(
            join: "Rejoindre",
            joinIn: "Rejoindre sur %@",
            startsIn: "dans %@",
            endsIn: "se termine dans %@",
            now: "Maintenant",
            free: "Plus rien aujourd’hui",
            freeDetail: "Le reste de la journée est libre",
            askCalendar: "Autorisez Calendrier pour voir votre prochaine réunion.",
            deniedCalendar: "Activez Calendrier dans Réglages pour voir votre prochaine réunion.",
            allow: "Autoriser",
            openSettings: "Ouvrir Réglages",
            pause: "Pause",
            minutesUnit: "min",
            hoursUnit: "h")
        case .it: return NotchMusicAgendaStrings(
            join: "Partecipa",
            joinIn: "Partecipa su %@",
            startsIn: "tra %@",
            endsIn: "finisce tra %@",
            now: "Ora",
            free: "Nient’altro oggi",
            freeDetail: "Il resto della giornata è libero",
            askCalendar: "Consenti Calendario per vedere la prossima riunione.",
            deniedCalendar: "Attiva Calendario in Impostazioni per vedere la prossima riunione.",
            allow: "Consenti",
            openSettings: "Apri Impostazioni",
            pause: "Pausa",
            minutesUnit: "min",
            hoursUnit: "h")
        case .ru: return NotchMusicAgendaStrings(
            join: "Войти",
            joinIn: "Войти в %@",
            startsIn: "через %@",
            endsIn: "закончится через %@",
            now: "Сейчас",
            free: "Сегодня больше ничего",
            freeDetail: "Остаток дня свободен",
            askCalendar: "Разрешите Календарь, чтобы видеть следующую встречу.",
            deniedCalendar: "Включите Календарь в Настройках, чтобы видеть следующую встречу.",
            allow: "Разрешить",
            openSettings: "Открыть Настройки",
            pause: "Пауза",
            minutesUnit: "мин",
            hoursUnit: "ч")
        case .tr: return NotchMusicAgendaStrings(
            join: "Katıl",
            joinIn: "%@ ile katıl",
            startsIn: "%@ sonra",
            endsIn: "%@ sonra bitiyor",
            now: "Şimdi",
            free: "Bugün başka bir şey yok",
            freeDetail: "Günün geri kalanı boş",
            askCalendar: "Sonraki toplantınızı görmek için Takvim’e izin verin.",
            deniedCalendar: "Sonraki toplantınızı görmek için Ayarlar’da Takvim’i açın.",
            allow: "İzin ver",
            openSettings: "Ayarlar’ı aç",
            pause: "Duraklat",
            minutesUnit: "dk",
            hoursUnit: "sa")
        case .ja: return NotchMusicAgendaStrings(
            join: "参加",
            joinIn: "%@で参加",
            startsIn: "あと%@",
            endsIn: "終了まで%@",
            now: "現在",
            free: "今日の予定はもうありません",
            freeDetail: "今日はこの後空いています",
            askCalendar: "次のミーティングを表示するにはカレンダーを許可してください。",
            deniedCalendar: "次のミーティングを表示するには設定でカレンダーをオンにしてください。",
            allow: "許可",
            openSettings: "設定を開く",
            pause: "一時停止",
            minutesUnit: "分",
            hoursUnit: "時間")
        case .ko: return NotchMusicAgendaStrings(
            join: "참가",
            joinIn: "%@에서 참가",
            startsIn: "%@ 후",
            endsIn: "%@ 후 종료",
            now: "지금",
            free: "오늘은 더 없음",
            freeDetail: "오늘 남은 시간은 비어 있습니다",
            askCalendar: "다음 회의를 보려면 캘린더를 허용하세요.",
            deniedCalendar: "다음 회의를 보려면 설정에서 캘린더를 켜세요.",
            allow: "허용",
            openSettings: "설정 열기",
            pause: "일시정지",
            minutesUnit: "분",
            hoursUnit: "시간")
        case .zhHans: return NotchMusicAgendaStrings(
            join: "加入",
            joinIn: "在 %@ 中加入",
            startsIn: "%@后",
            endsIn: "%@后结束",
            now: "现在",
            free: "今天没有其他安排",
            freeDetail: "今天余下时间都空闲",
            askCalendar: "允许访问日历以查看下一个会议。",
            deniedCalendar: "在设置中打开日历以查看下一个会议。",
            allow: "允许",
            openSettings: "打开设置",
            pause: "暂停",
            minutesUnit: "分钟",
            hoursUnit: "小时")
        case .zhTW: return NotchMusicAgendaStrings(
            join: "加入",
            joinIn: "在 %@ 中加入",
            startsIn: "%@後",
            endsIn: "%@後結束",
            now: "現在",
            free: "今天沒有其他行程",
            freeDetail: "今天其餘時間都有空",
            askCalendar: "允許取用行事曆以查看下一場會議。",
            deniedCalendar: "在設定中開啟行事曆以查看下一場會議。",
            allow: "允許",
            openSettings: "打開設定",
            pause: "暫停",
            minutesUnit: "分鐘",
            hoursUnit: "小時")
        case .zhHK: return NotchMusicAgendaStrings(
            join: "加入",
            joinIn: "在 %@ 中加入",
            startsIn: "%@後",
            endsIn: "%@後結束",
            now: "現在",
            free: "今天沒有其他行程",
            freeDetail: "今天其餘時間都有空",
            askCalendar: "允許取用行事曆以查看下一個會議。",
            deniedCalendar: "在設定中開啟行事曆以查看下一個會議。",
            allow: "允許",
            openSettings: "打開設定",
            pause: "暫停",
            minutesUnit: "分鐘",
            hoursUnit: "小時")
        case .uk: return NotchMusicAgendaStrings(
            join: "Приєднатися",
            joinIn: "Приєднатися в %@",
            startsIn: "через %@",
            endsIn: "закінчиться через %@",
            now: "Зараз",
            free: "Сьогодні більше нічого",
            freeDetail: "Решта дня вільна",
            askCalendar: "Дозвольте Календар, щоб бачити наступну зустріч.",
            deniedCalendar: "Увімкніть Календар у Параметрах, щоб бачити наступну зустріч.",
            allow: "Дозволити",
            openSettings: "Відкрити Параметри",
            pause: "Пауза",
            minutesUnit: "хв",
            hoursUnit: "год")
        }
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// A notice's second line with its accent, the end of it in a colour of its
// own: "Done after 4m · 2 open" with "2 open" in amber (#404; NotchNoticeView
// draws NotchNotice.accent the same way). The closed island and the taskbar
// both show it.

import type { Notice } from "./store";

export function NoticeDetail({ notice }: { notice: Pick<Notice, "detail" | "accent"> }) {
  const detail = notice.detail ?? "";
  const accent = notice.accent;
  if (!accent || !detail.endsWith(accent.text)) return <>{detail}</>;
  return (
    <>
      {detail.slice(0, detail.length - accent.text.length)}
      <span style={{ color: accent.color, fontWeight: 600 }}>{accent.text}</span>
    </>
  );
}

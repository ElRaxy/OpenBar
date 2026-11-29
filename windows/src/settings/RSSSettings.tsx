// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// Settings › Content › RSS (NotchRSSSettingsControls, #339): add a feed or a
// site that has one, rename, reorder and remove feeds, see why one failed,
// pick how often they are checked, and import or export OPML.

import { useLocale } from "../i18n";

import { AlertTriangle, ArrowDown, ArrowUp, Rss, Trash2 } from "lucide-react";
import { useEffect, useState } from "react";
import { bridge } from "../shared/bridge";
import { displayName, iconUrl } from "../rss/model";
import { subscribeRSS, useRSS } from "../rss/store";
import { addProblemText, problemText, S } from "../rss/strings";
import type { RSSAddProblem, RSSFeed, RSSInterval } from "../rss/types";
import { useSettings } from "./state";
import { Select, SubRow } from "./ui";
import "./rss-settings.css";

export function RSSOptions() {
  useLocale();
  useEffect(() => void subscribeRSS(), []);
  const feeds = useRSS((s) => s.feeds);
  const adding = useRSS((s) => s.adding);
  const interval = useSettings((s) => s.prefs.island.rssInterval);
  const set = useSettings((s) => s.island);
  const [draft, setDraft] = useState("");
  const [problem, setProblem] = useState<RSSAddProblem | null>(null);
  const [note, setNote] = useState<string | null>(null);

  const add = async () => {
    if (!draft.trim() || adding) return;
    setProblem(null);
    setNote(null);
    const result = await bridge.rss.add(draft);
    if (result) setProblem(result);
    else setDraft("");
  };
  const importOpml = async () => {
    setProblem(null);
    setNote(null);
    const result = await bridge.rss.importOpml(S.importOPML.replace("…", ""));
    if (typeof result === "number") setNote(S.imported(result));
    else if (result) setProblem(result);
  };

  return (
    <div className="rss-st">
      <p className="st-note">{S.feedsHint}</p>
      <form
        className="rss-st-add"
        onSubmit={(event) => {
          event.preventDefault();
          void add();
        }}
      >
        <input
          className="rss-st-input"
          type="text"
          inputMode="url"
          value={draft}
          placeholder={S.addPlaceholder}
          aria-label={S.addPlaceholder}
          spellCheck={false}
          disabled={adding}
          onChange={(event) => setDraft(event.target.value)}
        />
        <button type="submit" className="st-button is-accent" disabled={adding || !draft.trim()}>
          {S.add}
        </button>
      </form>
      {adding ? (
        <p className="rss-st-status" role="status">
          {S.adding}
        </p>
      ) : problem ? (
        <p className="rss-st-status is-problem" role="alert">
          {addProblemText(problem)}
        </p>
      ) : note ? (
        <p className="rss-st-status" role="status">
          {note}
        </p>
      ) : null}
      {feeds.length > 0 ? (
        <ul className="rss-st-feeds" aria-label={S.feeds}>
          {feeds.map((feed, index) => (
            <FeedRow key={feed.id} feed={feed} first={index === 0} last={index === feeds.length - 1} />
          ))}
        </ul>
      ) : null}
      <SubRow title={S.refreshEvery}>
        <Select<string>
          label={S.refreshEvery}
          value={String(interval)}
          onChange={(value) => set("rssInterval", Number(value) as RSSInterval)}
          options={[
            { value: "15", label: S.every15 },
            { value: "30", label: S.every30 },
            { value: "60", label: S.every60 },
          ]}
        />
      </SubRow>
      <div className="rss-st-opml">
        <button type="button" className="st-button" onClick={() => void importOpml()}>
          {S.importOPML}
        </button>
        <button
          type="button"
          className="st-button"
          disabled={feeds.length === 0}
          onClick={() => void bridge.rss.exportOpml(S.exportOPML.replace("…", ""))}
        >
          {S.exportOPML}
        </button>
      </div>
    </div>
  );
}

function FeedRow({ feed, first, last }: { feed: RSSFeed; first: boolean; last: boolean }) {
  useLocale();
  const [failed, setFailed] = useState(false);
  const icon = iconUrl(feed);
  const name = displayName(feed);
  return (
    <li className="rss-st-feed">
      {icon && !failed ? (
        <img className="rss-st-icon" src={icon} width={16} height={16} alt="" onError={() => setFailed(true)} />
      ) : (
        <Rss className="rss-st-icon is-fallback" size={16} aria-hidden="true" />
      )}
      <div className="rss-st-feed-text">
        <input
          key={feed.name}
          className="rss-st-input is-plain"
          type="text"
          defaultValue={feed.name}
          placeholder={feed.title || S.namePlaceholder}
          aria-label={`${S.namePlaceholder}: ${name}`}
          maxLength={80}
          spellCheck={false}
          onBlur={(event) => {
            const value = event.currentTarget.value.trim();
            if (value !== feed.name) void bridge.rss.rename(feed.id, value);
          }}
          onKeyDown={(event) => event.key === "Enter" && event.currentTarget.blur()}
        />
        <span className="rss-st-url" title={feed.url}>
          {feed.url}
        </span>
        {feed.problem ? (
          <span className="rss-st-problem">
            <AlertTriangle size={12} aria-hidden="true" />
            {problemText(feed.problem)}
          </span>
        ) : null}
      </div>
      <button
        type="button"
        className="st-icon-button"
        aria-label={`${name}: ${S.moveUp}`}
        title={S.moveUp}
        disabled={first}
        onClick={() => void bridge.rss.move(feed.id, -1)}
      >
        <ArrowUp size={14} aria-hidden="true" />
      </button>
      <button
        type="button"
        className="st-icon-button"
        aria-label={`${name}: ${S.moveDown}`}
        title={S.moveDown}
        disabled={last}
        onClick={() => void bridge.rss.move(feed.id, 1)}
      >
        <ArrowDown size={14} aria-hidden="true" />
      </button>
      <button
        type="button"
        className="st-icon-button"
        aria-label={`${name}: ${S.remove}`}
        title={S.remove}
        onClick={() => void bridge.rss.remove(feed.id)}
      >
        <Trash2 size={14} aria-hidden="true" />
      </button>
    </li>
  );
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// The RSS page (NotchRSSView.swift, #339): one list of cards from every feed,
// newest first. A click opens the post in the browser and marks it read; a
// right click offers Copy link. The top row picks one feed, refreshes, and
// marks everything shown as read.

import { formattingLocale, t, useLocale } from "../i18n";

import { CheckCheck, ChevronDown, LayoutGrid, RefreshCw, Rss } from "lucide-react";
import { useEffect, useState } from "react";
import { useIsland } from "../island/store";
import { EmptyState, IconButton } from "../island/views/Controls";
import type { PageProps } from "../island/views/Expanded";
import { bridge } from "../shared/bridge";
import { MenuButton, type MenuEntry, useMenu } from "../shared/ui/Menu";
import { ago, displayName, iconUrl, timeline } from "./model";
import { copyLink, openItem, setRead, useRSS } from "./store";
import { S } from "./strings";
import type { RSSFeed, RSSItem } from "./types";

/** Redraws the times once a minute while the page shows. */
function useMinute(): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 60_000);
    return () => clearInterval(timer);
  }, []);
  return now;
}

export function RSSPage(_: PageProps) {
  useLocale();
  const feeds = useRSS((s) => s.feeds);
  const items = useRSS((s) => s.items);
  const read = useRSS((s) => s.read);
  const filter = useRSS((s) => s.filter);
  const refreshing = useRSS((s) => s.refreshing);
  const received = useRSS((s) => s.received);
  const now = useMinute();
  const menu = useMenu();
  if (!received) return null;
  if (feeds.length === 0) {
    return (
      <div className="rss-empty">
        <EmptyState icon={Rss} title={S.noFeeds} detail={S.noFeedsHint} />
        <button
          type="button"
          className="n-pill-button is-prominent"
          onClick={() => void bridge.openSettings("content", "rss")}
        >
          {S.addFeeds}
        </button>
      </div>
    );
  }
  const list = timeline(items, feeds, filter);
  if (list.length === 0) return <EmptyState icon={Rss} title={refreshing ? S.loading : S.noPosts} />;
  const byId = new Map(feeds.map((f) => [f.id, f]));
  const seen = new Set(read);
  const locale = formattingLocale();
  return (
    <div className="rss-grid" role="list" aria-label={S.title}>
      {list.map((item) => {
        const unread = !seen.has(item.id);
        return (
          <Card
            key={item.id}
            item={item}
            feed={byId.get(item.feed)}
            unread={unread}
            time={ago(item.date, now, locale)}
            onMenu={(x, y) =>
              menu.open({ x, y }, [
                { label: S.openPost, onSelect: () => openItem(item) },
                { label: S.copyLink, onSelect: () => copyLink(item) },
                { kind: "separator" },
                { label: unread ? S.markRead : S.markUnread, onSelect: () => setRead([item.id], unread) },
              ])
            }
          />
        );
      })}
      {menu.menu}
    </div>
  );
}

function FeedIcon({ feed, size }: { feed: RSSFeed | undefined; size: number }) {
  const [failed, setFailed] = useState(false);
  const src = iconUrl(feed);
  if (!src || failed) return <Rss className="rss-feed-icon is-fallback" size={size} aria-hidden="true" />;
  return (
    <img
      className="rss-feed-icon"
      src={src}
      width={size}
      height={size}
      alt=""
      referrerPolicy="no-referrer"
      onError={() => setFailed(true)}
    />
  );
}

function Picture({ src }: { src: string }) {
  const [failed, setFailed] = useState(false);
  if (failed) return null;
  return (
    <img
      className="rss-picture"
      src={src}
      alt=""
      loading="lazy"
      referrerPolicy="no-referrer"
      onError={() => setFailed(true)}
    />
  );
}

function Card(props: {
  item: RSSItem;
  feed: RSSFeed | undefined;
  unread: boolean;
  time: string;
  onMenu(x: number, y: number): void;
}) {
  const { item, feed, unread, time } = props;
  const name = displayName(feed);
  return (
    <button
      type="button"
      role="listitem"
      className={`rss-card${unread ? " is-unread" : ""}`}
      title={item.link}
      aria-label={`${unread ? `${S.unread}: ` : ""}${item.title} · ${name} · ${time}`}
      onClick={() => openItem(item)}
      onContextMenu={(event) => {
        event.preventDefault();
        props.onMenu(event.clientX, event.clientY);
      }}
    >
      {item.image ? <Picture src={item.image} /> : null}
      <span className="rss-text">
        <span className="rss-title">{item.title}</span>
        <span className="rss-meta">
          {unread ? <span className="rss-dot" aria-hidden="true" /> : null}
          <FeedIcon feed={feed} size={12} />
          <span className="rss-feed">{name}</span>
          <span aria-hidden="true">·</span>
          <span className="rss-time">{time}</span>
        </span>
      </span>
    </button>
  );
}

/** The sections button (unless a quick button opens them) and the feed the page shows. */
export function RSSLeading() {
  useLocale();
  const feeds = useRSS((s) => s.feeds);
  const filter = useRSS((s) => s.filter);
  const hasExplore = useIsland((s) => s.settings.quickAccess.some((b) => b.action.kind === "explore"));
  const shown = filter ? displayName(feeds.find((f) => f.id === filter)) : S.allFeeds;
  const entries = (): MenuEntry[] => [
    { label: S.allFeeds, checked: filter === null, onSelect: () => useRSS.setState({ filter: null }) },
    { kind: "separator" },
    ...feeds.map((feed): MenuEntry => ({
      label: displayName(feed),
      checked: filter === feed.id,
      onSelect: () => useRSS.setState({ filter: feed.id }),
    })),
  ];
  return (
    <>
      {hasExplore ? null : (
        <IconButton
          icon={LayoutGrid}
          label={t("island.sections")}
          onClick={() => useIsland.getState().toggleSections()}
        />
      )}
      {feeds.length > 1 ? (
        <MenuButton
          className="dl-band-menu rss-band-menu"
          label={`${S.feeds}: ${shown}`}
          alignRight={false}
          entries={entries}
        >
          <span>{shown}</span>
          <ChevronDown size={10} strokeWidth={2.75} aria-hidden="true" />
        </MenuButton>
      ) : null}
    </>
  );
}

export function RSSTrailing() {
  useLocale();
  const feeds = useRSS((s) => s.feeds);
  const items = useRSS((s) => s.items);
  const read = useRSS((s) => s.read);
  const filter = useRSS((s) => s.filter);
  const refreshing = useRSS((s) => s.refreshing);
  const seen = new Set(read);
  const shownUnread = timeline(items, feeds, filter).filter((i) => !seen.has(i.id));
  if (feeds.length === 0) return null;
  return (
    <>
      <span className={refreshing ? "rss-refreshing" : undefined}>
        <IconButton
          icon={RefreshCw}
          label={S.refresh}
          disabled={refreshing || feeds.length === 0}
          onClick={() => void bridge.rss.refresh()}
        />
      </span>
      <IconButton
        icon={CheckCheck}
        label={S.markAllRead}
        disabled={shownUnread.length === 0}
        onClick={() =>
          setRead(
            shownUnread.map((i) => i.id),
            true,
          )
        }
      />
    </>
  );
}

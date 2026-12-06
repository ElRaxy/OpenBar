// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The Files page (NotchFilesView.swift; spec 05 §6.1). Tiles fill the
// page's height in rows and continue sideways; an empty shelf shows a
// dashed drop area. The top row holds the hint or "n selected" (or the ZIP's
// progress) on the left, and Create ZIP, Share and the trash on the right.
// How the last ZIP ended shows under the tiles.

import { t, useLocale } from "../i18n";

import {
  ChevronLeft,
  CircleCheck,
  FileArchive,
  FolderOpen,
  FolderPlus,
  Inbox,
  Share,
  Trash,
  Trash2,
  WandSparkles,
  X,
} from "lucide-react";
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { usePageLayer } from "../island/pageLayer";
import { EmptyState, IconButton } from "../island/views/Controls";
import { bridge } from "../shared/bridge";
import { onLinux } from "../shared/platform";
import { MenuButton } from "../shared/ui/Menu";
import { createZip } from "./actions";
import { FolderTile } from "./FolderTile";
import { bandTargets, holdsFile, visibleItems } from "./model";
import { currentFolder, currentItems, useFiles } from "./store";
import { S } from "./strings";
import { TILE, Tile } from "./Tile";
import "./files.css";

export function FilesPage() {
  useLocale();
  const items = useFiles(currentItems);
  const folderId = useFiles((s) => s.folderId);
  const selection = useFiles((s) => s.selection.ids);
  const closeFolder = useFiles((s) => s.closeFolder);
  // Escape clears selection, then returns from the folder to the shelf.
  usePageLayer(folderId !== null, closeFolder);
  usePageLayer(selection.size > 0, () => useFiles.getState().clearSelection());
  return (
    <div className={`fl-page${folderId ? " is-folder" : ""}`}>
      {items.length > 0 ? (
        <Rail key={folderId ?? "shelf"} />
      ) : folderId ? (
        <EmptyState icon={FolderOpen} title={S.emptyFolder} />
      ) : (
        <div className="fl-empty">
          <svg className="fl-empty-outline" aria-hidden="true">
            <rect />
          </svg>
          <EmptyState icon={Inbox} title={S.dropHint} />
        </div>
      )}
      <ArchiveStatus />
    </div>
  );
}

/** Rows fill the height; columns run on sideways and scroll (ShelfTileLayout sideways). */
function Rail() {
  useLocale();
  const items = useFiles(currentItems);
  const expanded = useFiles((s) => s.expanded);
  const arrivals = useFiles((s) => s.arrivals);
  const folderId = useFiles((s) => s.folderId);
  const tiles = visibleItems(items, expanded);
  const ref = useRef<HTMLDivElement>(null);
  const previousArrivals = useRef(folderId ? arrivals : 0);
  const [rows, setRows] = useState(1);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const fit = () =>
      setRows(
        Math.max(1, Math.floor((el.clientHeight - 2 * TILE.inset + TILE.spacing) / (TILE.height + TILE.spacing))),
      );
    fit();
    const observer = new ResizeObserver(fit);
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  // Something new arrives at the end: bring it into view.
  useEffect(() => {
    const el = ref.current;
    if (!el || previousArrivals.current === arrivals) return;
    previousArrivals.current = arrivals;
    const smooth = !window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    el.scrollTo({ left: el.scrollWidth, behavior: smooth ? "smooth" : "auto" });
  }, [arrivals]);

  return (
    <div
      ref={ref}
      className="fl-rail"
      role="listbox"
      aria-multiselectable="true"
      style={{ gridTemplateRows: `repeat(${rows}, ${TILE.height}px)` }}
      onWheel={(e) => {
        // A mouse wheel scrolls the strip sideways.
        if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) e.currentTarget.scrollLeft += e.deltaY;
      }}
    >
      {tiles.map((item) =>
        item.kind === "folder" ? <FolderTile key={item.id} item={item} /> : <Tile key={item.id} item={item} />,
      )}
    </div>
  );
}

/** How the last ZIP ended (NotchFilesView.archiveStatus). */
function ArchiveStatus() {
  useLocale();
  const zip = useFiles((s) => s.zip);
  if (zip.running) return null;
  if (zip.failure && zip.failure.kind !== "cancelled") {
    return <p className="fl-status is-failure">{S.failure(zip.failure)}</p>;
  }
  if (zip.outputs.length > 0) {
    return (
      <div className="fl-status">
        <span className="fl-saved">
          <CircleCheck size={12} strokeWidth={2.5} aria-hidden="true" />
          {S.saved}
        </span>
        <button type="button" className="fl-status-button" onClick={() => void bridge.files.revealOutputs()}>
          {S.showInExplorer}
        </button>
      </div>
    );
  }
  if (zip.cancelled) return <p className="fl-status">{S.cancelled}</p>;
  return null;
}

/** The band's left: the ZIP's progress, else guidance or how many are selected. */
export function FilesLeading() {
  useLocale();
  const zip = useFiles((s) => s.zip);
  const count = useFiles((s) => s.selection.ids.size);
  const empty = useFiles((s) => s.items.length === 0);
  const folder = useFiles(currentFolder);
  const closeFolder = useFiles((s) => s.closeFolder);
  const content = zip.running ? (
    <ArchiveProgress />
  ) : count > 0 ? (
    <span className="fl-selected">{S.selected(count)}</span>
  ) : null;
  if (folder) {
    return (
      <div className="fl-folder-heading">
        <IconButton icon={ChevronLeft} label={t("island.back")} onClick={closeFolder} />
        <h2 className="fl-folder-heading-name" title={folder.title}>
          {folder.title}
        </h2>
        {content}
      </div>
    );
  }
  if (content || empty) return content;
  return (
    <span className="fl-hint" title={S.hint}>
      {S.hint}
    </span>
  );
}

function ArchiveProgress() {
  const zip = useFiles((s) => s.zip);
  const progress = `${S.archive} · ${S.progress(zip.completed, zip.total)}`;
  return (
    <div className="fl-progress" role="status" aria-label={progress}>
      <span className="fl-spinner" aria-hidden="true" />
      <span className="fl-progress-text">{progress}</span>
      <IconButton icon={X} label={S.cancel} disabled={zip.cancelled} onClick={() => void bridge.files.cancelZip()} />
    </div>
  );
}

/** The band's right: Create ZIP, Share, then the trash (NotchFilesView.shelfActions). */
export function FilesTrailing() {
  const folderId = useFiles((s) => s.folderId);
  return <ShelfActions key={folderId ?? "shelf"} insideFolder={folderId !== null} />;
}

function ShelfActions({ insideFolder }: { insideFolder: boolean }) {
  useLocale();
  const items = useFiles(currentItems);
  const selection = useFiles((s) => s.selection.ids);
  const running = useFiles((s) => s.zip.running);
  const [wand, setWand] = useState<HTMLElement | null>(null);
  const [folder, setFolder] = useState<HTMLElement | null>(null);
  const targets = () => {
    const state = useFiles.getState();
    return bandTargets(currentItems(state), state.selection.ids).map((item) => item.id);
  };
  const files = holdsFile(bandTargets(items, selection));
  return (
    <div className="fl-band">
      {!insideFolder ? (
        <IconButton
          icon={FolderPlus}
          label={S.newFolder}
          selected={folder !== null}
          onClick={(event) => setFolder(folder ? null : event.currentTarget)}
        />
      ) : null}
      {folder ? <NewFolderPopover anchor={folder} onClose={() => setFolder(null)} /> : null}
      {items.length > 0 ? (
        <>
          <span className="fl-wand">
            <IconButton
              icon={WandSparkles}
              label={S.archive}
              selected={wand !== null}
              disabled={!files || running}
              onClick={(e) => setWand(wand ? null : e.currentTarget)}
            />
          </span>
          {wand ? (
            <ZipPopover anchor={wand} onClose={() => setWand(null)} onZip={() => void createZip(targets())} />
          ) : null}
          {/* Linux has no Share sheet. */}
          {onLinux() ? null : (
            <IconButton
              icon={Share}
              label={S.share}
              disabled={!files}
              onClick={() => void bridge.files.share(targets())}
            />
          )}
          {selection.size === 0 && !insideFolder ? (
            <MenuButton
              className="n-icon-button"
              label={S.clearAll}
              disabled={running}
              entries={() => [
                { label: S.clearAll, destructive: true, onSelect: () => void bridge.files.clear() },
                { label: S.cancel },
              ]}
            >
              <Trash size={14} strokeWidth={2} />
            </MenuButton>
          ) : (
            <IconButton
              icon={Trash2}
              label={S.removeSelected}
              disabled={running || selection.size === 0}
              onClick={() => void bridge.files.remove([...useFiles.getState().selection.ids])}
            />
          )}
        </>
      ) : null}
    </div>
  );
}

function NewFolderPopover({ anchor, onClose }: { anchor: HTMLElement; onClose(): void }) {
  const [title, setTitle] = useState("");
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  return (
    <FilesPopover anchor={anchor} onClose={onClose} label={S.newFolder} className="fl-folder-popover">
      <form
        className="fl-folder-form"
        onSubmit={async (event) => {
          event.preventDefault();
          if (!title.trim() || saving) return;
          setSaving(true);
          setFailed(false);
          if (await bridge.files.createFolder(title.trim())) {
            onClose();
          } else {
            setFailed(true);
            setSaving(false);
          }
        }}
      >
        <label>
          {S.folderName}
          <input value={title} onChange={(event) => setTitle(event.target.value)} maxLength={80} autoFocus />
        </label>
        {failed ? <p role="alert">{S.folderFailed}</p> : null}
        <div className="fl-folder-actions">
          <button type="button" onClick={onClose} disabled={saving}>
            {S.cancel}
          </button>
          <button type="submit" className="fl-folder-create" disabled={!title.trim() || saving}>
            {S.createFolder}
          </button>
        </div>
      </form>
    </FilesPopover>
  );
}

/** The wand's popover: Create ZIP and what it does (270 wide, 14 in). */
function ZipPopover(props: { anchor: HTMLElement; onClose(): void; onZip(): void }) {
  useLocale();
  return (
    <FilesPopover anchor={props.anchor} onClose={props.onClose} label={S.archive}>
      <button
        type="button"
        className="fl-popover-action"
        onClick={() => {
          props.onClose();
          props.onZip();
        }}
      >
        <FileArchive size={14} strokeWidth={2} aria-hidden="true" />
        {S.archive}
      </button>
      <p>{S.archiveHint}</p>
    </FilesPopover>
  );
}

function FilesPopover(props: {
  anchor: HTMLElement;
  onClose(): void;
  label: string;
  children: ReactNode;
  className?: string;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number; maxWidth?: number } | null>(null);
  usePageLayer(true, props.onClose);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const at = props.anchor.getBoundingClientRect();
    // Inside the open island: only its shape takes the pointer on Windows.
    const island = document.querySelector(".n-expanded")?.getBoundingClientRect();
    const right = (island?.right ?? window.innerWidth) - 12;
    const left = (island?.left ?? 0) + 12;
    setPos({
      left: Math.max(left, Math.min(at.left + at.width / 2 - el.offsetWidth / 2, right - el.offsetWidth)),
      top: at.bottom + 6,
      maxWidth: props.className ? Math.max(1, right - left) : undefined,
    });
  }, [props.anchor, props.className]);
  useEffect(() => {
    const outside = (e: PointerEvent) => {
      const target = e.target as Node;
      if (!ref.current?.contains(target) && !props.anchor.contains(target)) props.onClose();
    };
    document.addEventListener("pointerdown", outside, true);
    return () => document.removeEventListener("pointerdown", outside, true);
  }, [props.anchor]);
  return createPortal(
    <div
      ref={ref}
      className={`u-menu fl-popover${props.className ? ` ${props.className}` : ""}`}
      role="dialog"
      aria-label={props.label}
      style={pos ?? { left: -9999, top: -9999 }}
    >
      {props.children}
    </div>,
    document.body,
  );
}

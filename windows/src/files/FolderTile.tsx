// SPDX-License-Identifier: GPL-3.0-or-later

import { Pin, PinOff, X } from "lucide-react";
import { useLocale } from "../i18n";
import { bridge } from "../shared/bridge";
import { useMenu } from "../shared/ui/Menu";
import { leafCount } from "./model";
import { useFiles } from "./store";
import { S } from "./strings";
import { TILE, TilePicture } from "./Tile";
import type { ShelfItem } from "./types";

function* previewItems(items: ShelfItem[]): Generator<ShelfItem> {
  for (const item of items) {
    if (item.kind === "batch") yield* previewItems(item.children ?? []);
    else yield item;
  }
}

export function FolderTile({ item }: { item: ShelfItem }) {
  useLocale();
  const dropTarget = useFiles((s) => s.dropFolder === item.id);
  const openFolder = useFiles((s) => s.openFolder);
  const menu = useMenu();
  const previews = [];
  for (const child of previewItems(item.children ?? [])) {
    previews.push(child);
    if (previews.length === 3) break;
  }
  const count = S.itemCount(leafCount(item));

  return (
    <>
      <button
        type="button"
        className={`fl-folder fl-tile${dropTarget ? " is-drop-target" : ""}`}
        data-folder-id={item.id}
        role="option"
        aria-label={`${item.title}, ${count}`}
        aria-selected={false}
        title={item.title}
        style={{ width: TILE.width, height: TILE.height }}
        onClick={() => openFolder(item.id)}
        onContextMenu={(event) => {
          event.preventDefault();
          menu.open({ x: event.clientX, y: event.clientY }, [
            {
              label: item.pinned ? S.unpin : S.pin,
              icon: item.pinned ? PinOff : Pin,
              onSelect: () => void bridge.files.togglePin(item.id),
            },
            { label: S.dissolveFolder, icon: X, onSelect: () => void bridge.files.dissolveFolder(item.id) },
          ]);
        }}
      >
        <span className="fl-folder-back" aria-hidden="true" />
        {previews.length ? <span className="fl-folder-paper" aria-hidden="true" /> : null}
        <span className="fl-folder-previews" aria-hidden="true">
          {previews.map((child, index) => (
            <span
              className="fl-folder-preview"
              key={child.id}
              style={{ ["--fl-preview-index" as string]: index, ["--fl-preview-last" as string]: previews.length - 1 }}
            >
              <TilePicture item={child} />
            </span>
          ))}
        </span>
        <span className="fl-folder-front">
          <span className="fl-folder-name">{item.title}</span>
          <span className="fl-folder-count">{count}</span>
          {item.pinned ? <Pin size={8} className="fl-folder-pin" aria-label={S.pinned} /> : null}
        </span>
      </button>
      {menu.menu}
    </>
  );
}

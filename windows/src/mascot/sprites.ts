// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Openbar

// The old companion's sprites (Resources/Companion, rendered in Blender by
// Tools/companion). The pixel companion (pixel.ts) no longer draws them;
// they stay for the art tables' tests. Vite gives each its own URL, so
// nothing loads one unless asked.

const files = import.meta.glob("../../../Resources/Companion/*.webp", {
  eager: true,
  query: "?url",
  import: "default",
}) as Record<string, string>;

const urls = new Map<string, string>();
for (const [path, url] of Object.entries(files)) {
  const name = path.slice(path.lastIndexOf("/") + 1, -".webp".length);
  urls.set(name, url);
}

/** The URL of the sprite `name` (as model.ts names them), or null when there is none. */
export const spriteUrl = (name: string | null): string | null => (name ? (urls.get(name) ?? null) : null);

/** Every sprite name there is, for the tests. */
export const spriteNames = () => [...urls.keys()];

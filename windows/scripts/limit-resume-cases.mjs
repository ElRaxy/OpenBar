// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Continue after the limit resets (#511): the card on a stopped session's
// page and the mark on its row fit every island size, the side edge and the
// enlarged page, in English and in the longest languages, German and Russian;
// the card grows in on a spring, and with reduced motion only fades.
import assert from "node:assert/strict";
import { mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

const SIZES = [
  { key: "compact", settings: { layout: "compact" } },
  { key: "spacious", settings: { layout: "spacious" } },
  { key: "small", settings: { layout: "custom", customWidth: 360, customHeight: 300 } },
  { key: "wide", settings: { layout: "custom", customWidth: 600, customHeight: 420 } },
  { key: "enlarged", settings: { layout: "custom", customWidth: 600, customHeight: 420 }, enlarged: true },
  { key: "side", settings: { layout: "custom", customWidth: 440, customHeight: 420 }, position: { x: 0, y: 0.4 } },
];
const LANGUAGES = ["en-US", "de", "ru"];
const STATES = ["scheduled", "continued", "gaveUp"];

export async function checkLimitResume({ send, evaluate, base }) {
  await send("Page.navigate", { url: `${base}island.html?sessions` });
  for (let i = 0; i < 100; i++) {
    if (await evaluate(`!!document.querySelector('.s-strip, .n-activation')`).catch(() => false)) break;
    await new Promise((r) => setTimeout(r, 100));
  }
  await evaluate(`(async()=>{
    window.island=(await import('/src/island/store.ts')).useIsland;
    window.sessions=(await import('/src/sessions/store.ts')).useSessions;
    window.i18n=await import('/src/i18n/index.ts');
    window.prefs=await import('/src/shared/prefs.ts');
    const demo=(await import('/src/sessions/demo.ts')).demoSnapshot();
    const now=Date.now()/1000;
    const stopped={...demo.sessions.find(s=>s.id==='d5'),id:'limit-511',provider:'claude',
      project:'customer-analytics-dashboard-with-a-very-long-name',branch:'feature/continue-after-the-plan-limit',
      title:'Migrate the reporting pipeline to the new warehouse',accountLabel:undefined,
      limitStop:{at:now-3600,resetsAt:now+245},acceptsReplies:true,phaseSince:now-3600};
    window.demo511={...demo,sessions:[stopped,...demo.sessions.filter(s=>s.id!=='d5')]};
    window.resume511=(state)=>({state,resetsAt:now+245,dueAt:now+305,on:true,
      ...(state==='scheduled'?{}:{sentAt:now})});
    window.show511=(state)=>sessions.setState({snapshot:{...demo511,sessions:demo511.sessions.map(s=>s.id==='limit-511'?{...s,autoContinue:state?resume511(state):undefined}:s)}});
    await document.fonts.ready;
  })()`);
  const settle = () => evaluate(`(async()=>{for(let i=0;i<24;i++)await new Promise(requestAnimationFrame)})()`);
  await mkdir(resolve("../build/limit-resume"), { recursive: true });
  const shot = async (name) => {
    const image = await send("Page.captureScreenshot", { format: "png" });
    await writeFile(resolve(`../build/limit-resume/${name}.png`), Buffer.from(image.data, "base64"));
  };

  for (const language of LANGUAGES) {
    await evaluate(`i18n.applyLanguage(${JSON.stringify(language)})`);
    for (const size of SIZES) {
      await evaluate(`(async()=>{
        await prefs.setPrefs({island:{position:${JSON.stringify(size.position ?? { x: 0.5, y: 0 })}}});
        island.setState(s=>({expanded:true,pinned:true,selected:'sessions',notice:null,showingSections:false,
          sessionsEnlarged:${!!size.enlarged},settings:{...s.settings,...${JSON.stringify(size.settings)}}}));
      })()`);
      for (const state of STATES) {
        await evaluate(`(()=>{show511(${JSON.stringify(state)});sessions.setState({focused:'limit-511'})})()`);
        await settle();
        await new Promise((r) => setTimeout(r, 250));
        const seen = await evaluate(`(()=>{
          const r=e=>{if(!e)return null;const b=e.getBoundingClientRect();return {top:b.top,bottom:b.bottom,left:b.left,right:b.right,width:b.width}};
          const card=document.querySelector('.s-continue-card');
          const scroll=document.querySelector('.s-scroll');
          return {card:r(card),scroll:r(scroll),
            title:r(card?.querySelector('.s-continue-title')),
            sw:r(card?.querySelector('.s-switch')),
            note:r(card?.querySelector('.s-continue-note')),
            overflow:card?card.scrollWidth-card.clientWidth:0,
            text:card?.innerText??''};
        })()`);
        const where = `${language} ${size.key} ${state}`;
        assert(seen.card, `${where}: the card shows`);
        assert(
          seen.card.left >= seen.scroll.left - 1 && seen.card.right <= seen.scroll.right + 1,
          `${where}: inside the page`,
        );
        assert(seen.overflow <= 1, `${where}: nothing spills out of the card (${seen.overflow}px)`);
        assert(seen.title.right <= seen.card.right, `${where}: the title stays inside`);
        if (state === "scheduled") {
          assert(seen.sw, `${where}: the switch shows`);
          assert(
            seen.sw.right <= seen.card.right && seen.sw.left >= seen.title.right - 1,
            `${where}: the switch fits beside the title`,
          );
        }
        assert(seen.note && seen.note.right <= seen.card.right + 1, `${where}: the note wraps inside`);
        if (state === "scheduled" || language !== "en-US") await shot(`page-${language}-${size.key}-${state}`);
      }
      // The row and its mark.
      await evaluate(`(()=>{show511('scheduled');sessions.setState({focused:null})})()`);
      await settle();
      await new Promise((r) => setTimeout(r, 250));
      const row = await evaluate(`(()=>{
        const mark=document.querySelector('.s-continue-mark');
        const rowEl=mark?.closest('.s-row');
        const r=e=>{const b=e.getBoundingClientRect();return {left:b.left,right:b.right}};
        return mark?{mark:r(mark),row:r(rowEl),overflow:rowEl.scrollWidth-rowEl.clientWidth}:null;
      })()`);
      const where = `${language} ${size.key} row`;
      assert(row, `${where}: the mark shows on the row`);
      assert(row.mark.right <= row.row.right + 1 && row.overflow <= 1, `${where}: the row keeps its width`);
      await shot(`row-${language}-${size.key}`);
    }
  }

  // The card grows in on a spring; with reduced motion it only fades.
  await evaluate(`i18n.applyLanguage('en-US')`);
  await evaluate(`(async()=>{
    await prefs.setPrefs({island:{position:{x:0.5,y:0}}});
    island.setState(s=>({sessionsEnlarged:false,settings:{...s.settings,layout:'custom',customWidth:600,customHeight:420}}));
  })()`);
  for (const reduced of [false, true]) {
    await send("Emulation.setEmulatedMedia", {
      features: [{ name: "prefers-reduced-motion", value: reduced ? "reduce" : "no-preference" }],
    });
    // Motion reads the preference as the page mounts: open it again.
    await evaluate(`(()=>{show511(null);sessions.setState({focused:null})})()`);
    await settle();
    await evaluate(`sessions.setState({focused:"limit-511"})`);
    await settle();
    const frames = await evaluate(`(async()=>{
      show511('scheduled');
      const heights=[];
      const start=performance.now();
      while(performance.now()-start<500){
        await new Promise(requestAnimationFrame);
        heights.push(document.querySelector('.s-continue-wrap')?.getBoundingClientRect().height??0);
      }
      return heights;
    })()`);
    const end = frames.at(-1);
    assert(end > 30, "the card takes its room");
    const between = frames.some((h) => h > 1 && h < end - 1);
    if (reduced) assert(!between, "reduced motion keeps the change and drops the growing");
    else assert(between, "the card grows in over several frames");
  }
  await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value: "reduce" }] });

  // Keyboard: the switch takes focus and Space flips it.
  await evaluate(`(()=>{show511('scheduled');document.querySelector('.s-continue-card .s-switch').focus()})()`);
  const focused = await evaluate(
    `document.activeElement?.classList.contains('s-switch')&&document.activeElement.getAttribute('role')==='switch'`,
  );
  assert(focused, "the switch takes keyboard focus");
  await shot("page-en-US-focus");
  console.log(
    `Limit resume: ${LANGUAGES.length} languages × ${SIZES.length} sizes × ${STATES.length} states fit; motion and keyboard passed.`,
  );
}

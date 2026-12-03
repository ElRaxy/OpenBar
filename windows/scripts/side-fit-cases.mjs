// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
import assert from "node:assert/strict";
import { mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

/** Room every figure, icon and reading keeps from the outline in the check, in CSS px. */
const MARGIN = 3;

const S = (id, provider, phase) => ({ id, provider, phase });
/** What the strips stand up for: sessions in every phase and number, marks, and each other activity. */
const SCENES = [
  {
    key: "one",
    query: "sessions",
    sessions: [S("fit-a1", "claude", "runningTool")],
    counts: { waiting: 0, working: 1, finished: 0 },
  },
  {
    key: "five",
    query: "sessions",
    sessions: [
      S("fit-b1", "claude", "generating"),
      S("fit-b2", "codex", "runningTool"),
      S("fit-b3", "gemini", "runningTool"),
      S("fit-b4", "cursor", "waitingInput"),
      S("fit-b5", "droid", "finished"),
    ],
    counts: { waiting: 1, working: 3, workingCodex: 1, workingGemini: 1, finished: 1 },
  },
  {
    key: "ask",
    query: "sessions",
    sessions: [S("fit-c1", "claude", "waitingPermission"), S("fit-c2", "kiro", "generating")],
    counts: { waiting: 1, working: 1, finished: 0 },
  },
  {
    key: "marks",
    query: "sessions",
    figures: "off",
    sessions: [
      S("fit-d1", "claude", "waitingPermission"),
      S("fit-d2", "codex", "runningTool"),
      S("fit-d3", "claude", "runningTool"),
    ],
    counts: { waiting: 1, working: 2, workingCodex: 1, finished: 0 },
  },
  { key: "music", query: "music", idle: "music" },
  { key: "timer", query: "timer=stopwatch" },
  { key: "calendar", query: "calendar" },
  { key: "battery", query: "", battery: 100 },
  { key: "muted", query: "", microphone: { muted: true, deafened: false } },
  { key: "deafened", query: "", microphone: { muted: true, deafened: true } },
];

/** Every setting that shapes a side strip, at its ends and in between, on both side edges and scales. */
function configs(scales = [1, 1.25, 1.5, 2]) {
  const list = [];
  for (const x of [0, 1])
    for (const silhouette of ["notch", "capsule"])
      for (const dpr of scales)
        for (const notchHeight of silhouette === "notch" ? [20, 24, 40, 64] : [24])
          for (const shoulderWidth of silhouette === "notch" ? [0, 100, 300] : [100])
            for (const roundness of [0, 100, 200])
              for (const fitHeight of silhouette === "capsule" ? [-4, 0, 4] : [0])
                list.push({ x, silhouette, dpr, notchHeight, shoulderWidth, roundness, fitHeight });
  return list;
}

/**
 * On a left or right edge nothing a strip shows comes within MARGIN of its
 * outline (a notch's ears and rounded corners included) or overlaps anything
 * else it shows, for every scene and every Notch fit, Capsule fit, roundness
 * and display scale.
 */
export async function checkSideFit({ send, evaluate, base }) {
  await mkdir(resolve("../build"), { recursive: true });
  let checked = 0;
  const failures = [];
  // SIDE_FIT_SCENES=one,music runs only those scenes; =none only the width and hover check.
  const only = process.env.SIDE_FIT_SCENES?.split(",");
  for (const scene of SCENES.filter((s) => !only || only.includes(s.key))) {
    await send("Page.navigate", { url: `${base}island.html?${scene.query}` });
    for (let i = 0; i < 100; i++) {
      if (await evaluate(`!!document.querySelector('.island-frame')`).catch(() => false)) break;
      await new Promise((r) => setTimeout(r, 100));
    }
    const results = await evaluate(`(async () => {
      const {useIsland}=await import('/src/island/store.ts');
      await document.fonts.ready;
      ${
        scene.microphone
          ? `const {bridge}=await import('/src/shared/bridge.ts');
             const {subscribeMicrophone}=await import('/src/microphone/Microphone.tsx');
             bridge.microphone.snapshot=async()=>({recording:true,systemMuted:false,level:0,
               discord:${JSON.stringify(scene.microphone)}});
             await subscribeMicrophone();`
          : ""
      }
      ${
        scene.sessions
          ? `const demo=await import('/src/sessions/demo.ts'); const {useSessions}=await import('/src/sessions/store.ts');
             const t=Date.now()/1000; const tpl=demo.demoSnapshot().sessions[0];
             const sessions=${JSON.stringify(scene.sessions)}.map(s=>({...tpl,...s,
               permission:s.phase==='waitingPermission'?tpl.permission:undefined,phaseSince:t-240,title:'Fit '+s.id}));
             useSessions.getState().receive({sessions,counts:${JSON.stringify(scene.counts)},previews:true,hooksInstalled:true});`
          : ""
      }
      ${
        scene.battery
          ? `const {useBattery}=await import('/src/island/battery.ts');
             useBattery.setState({battery:{percent:${scene.battery},charging:false,pluggedIn:false,rateWatts:null,
               secondsLeft:null,healthPercent:null,cycleCount:null}});`
          : ""
      }
      const frame=document.querySelector('.island-frame');
      const settle=async()=>{
        let last='', r;
        for (let i=0;i<60;i++) { await new Promise(requestAnimationFrame); r=frame.getBoundingClientRect();
          const k=[r.left,r.top,r.width,r.height].map(Math.round).join(); if (k===last && i>3) break; last=k; }
        return r;
      };
      const all=${JSON.stringify(configs(scene.microphone ? [1, 1.25, 1.5, 2, 2.5, 3, 4, 5] : undefined))};
      const out=[];
      // The first layout after loading still settles; measure it twice.
      for (const c of [all[0], ...all]) {
        useIsland.setState(s=>({expanded:false,notice:null,peeking:false,activityPickerOpen:false,devicePixelRatio:c.dpr,
          settings:{...s.settings,silhouette:c.silhouette,position:{x:c.x,y:0.5},notchHeight:c.notchHeight,
            shoulderWidth:c.shoulderWidth,roundness:c.roundness,capsuleFit:{...s.settings.capsuleFit,height:c.fitHeight,
              ${scene.microphone ? "width:c.fitHeight*10,drop:c.roundness/10," : ""}},
            sideFigures:${JSON.stringify(scene.figures ?? "moving")},
            idleContent:${scene.battery ? "'battery'" : scene.idle ? `'${scene.idle}'` : "'none'"}}}));
        let fr=await settle();
        if (useIsland.getState().expanded) { useIsland.setState({expanded:false}); fr=await settle(); }
        const path=frame.querySelector('.island-backdrop path');
        const content=frame.querySelector('.island-content');
        const boxes=[];
        const take=(r,what)=>{ if (r.width>=0.5 && r.height>=0.5) boxes.push({r,what}); };
        const shown=(el)=>{ for (let a=el; a && a!==frame; a=a.parentElement) if (Number(getComputedStyle(a).opacity)<0.02) return false; return getComputedStyle(el).visibility!=='hidden'; };
        for (const el of content.querySelectorAll('*')) {
          if (el.closest('.side-figure') && !el.classList.contains('side-figure')) continue;
          if (!shown(el)) continue;
          // A figure's box is everything it may ever draw (spriteExtent).
          if (el.classList.contains('side-figure')) { take(el.getBoundingClientRect(),'figure'); continue; }
          if (el.tagName==='svg'||el.tagName==='IMG') { take(el.getBoundingClientRect(),el.tagName); continue; }
          if (el.closest('svg')) continue;
          for (const n of el.childNodes) if (n.nodeType===3 && n.textContent.trim()) {
            const range=document.createRange(); range.selectNodeContents(n);
            for (const r of range.getClientRects()) take(r,'text '+n.textContent.trim());
          }
          const cs=getComputedStyle(el);
          if (!el.children.length && !el.textContent.trim() && (cs.backgroundColor!=='rgba(0, 0, 0, 0)'||cs.backgroundImage!=='none')
            && !el.matches('.side-stack,.n-activation')) take(el.getBoundingClientRect(),'box '+el.className);
        }
        const bad=[];
        ${
          scene.microphone
            ? `const marks=[...content.querySelectorAll('.mic-strip svg, .mic-strip .mic-muted-dot')];
               const expected=${scene.microphone.deafened ? 3 : 2};
               if(marks.length!==expected) bad.push('missing microphone status marks');
               for(const mark of marks) {
                 const r=mark.getBoundingClientRect();
                 if(Math.abs((r.left+r.right)/2-(fr.left+fr.right)/2)>1)
                   bad.push('microphone status mark is off center');
               }
               for(let i=1;i<marks.length;i++) {
                 if(marks[i-1].getBoundingClientRect().bottom>=marks[i].getBoundingClientRect().top)
                   bad.push('microphone status marks are not stacked with a gap');
               }`
            : ""
        }
        const M=${MARGIN};
        for (const {r,what} of boxes) {
          const points=[[r.left-M,r.top-M],[r.right+M,r.top-M],[r.left-M,r.bottom+M],[r.right+M,r.bottom+M],
            [(r.left+r.right)/2,r.top-M],[(r.left+r.right)/2,r.bottom+M],[r.left-M,(r.top+r.bottom)/2],[r.right+M,(r.top+r.bottom)/2]];
          if (points.some(([x,y])=>!path.isPointInFill(new DOMPoint(x-fr.left,y-fr.top)))) bad.push(what+' is within '+M+' px of the outline');
        }
        const inside=(p,q)=>p.left>=q.left-0.5&&p.right<=q.right+0.5&&p.top>=q.top-0.5&&p.bottom<=q.bottom+0.5;
        for (let i=0;i<boxes.length;i++) for (let j=i+1;j<boxes.length;j++) {
          const a=boxes[i].r, b=boxes[j].r;
          if (a.left<b.right-0.5&&b.left<a.right-0.5&&a.top<b.bottom-0.5&&b.top<a.bottom-0.5&&!inside(a,b)&&!inside(b,a))
            bad.push(boxes[i].what+' overlaps '+boxes[j].what);
        }
        out.push({c,size:[Math.round(fr.width),Math.round(fr.height)],count:boxes.length,bad});
      }
      return out.slice(1);
    })()`);
    for (const r of results) {
      checked++;
      if (r.count === 0) failures.push(`${scene.key} ${JSON.stringify(r.c)}: shows nothing`);
      else if (r.bad.length)
        failures.push(`${scene.key} ${JSON.stringify(r.c)} ${r.size}: ${r.bad.slice(0, 3).join("; ")}`);
    }
    if (scene.key === "five") {
      const shot = await send("Page.captureScreenshot", { format: "png" });
      await writeFile(resolve("../build/side-fit.png"), Buffer.from(shot.data, "base64"));
    }
  }
  assert.equal(failures.length, 0, `Side strips come too close to their outline:\n${failures.slice(0, 20).join("\n")}`);
  await checkWidthAndHover({ send, evaluate, base });
  console.log(
    `Side fit passed: ${checked} strips across both side edges, notch and capsule shapes, display scales, and fit settings keep ${MARGIN} px from their outline and from each other.`,
  );
}

/** Notch fit's width lengthens a side strip (it must not only move it), and the pointer swells it a little. */
async function checkWidthAndHover({ send, evaluate, base }) {
  await send("Page.navigate", { url: `${base}island.html?sessions` });
  for (let i = 0; i < 100; i++) {
    if (await evaluate(`!!document.querySelector('.island-frame')`).catch(() => false)) break;
    await new Promise((r) => setTimeout(r, 100));
  }
  const result = await evaluate(`(async () => {
    const {useIsland}=await import('/src/island/store.ts');
    const demo=await import('/src/sessions/demo.ts'); const {useSessions}=await import('/src/sessions/store.ts');
    const t=Date.now()/1000; const tpl=demo.demoSnapshot().sessions[0];
    const sessions=['claude','gemini'].map((provider,i)=>({...tpl,id:'w'+i,provider,phase:'runningTool',permission:undefined,phaseSince:t-60}));
    useSessions.getState().receive({sessions,counts:{waiting:0,working:2,workingGemini:1,finished:0},previews:true,hooksInstalled:true});
    const frame=document.querySelector('.island-frame');
    const settle=async()=>{ let last='', r; for (let i=0;i<60;i++){ await new Promise(requestAnimationFrame); r=frame.getBoundingClientRect();
      const k=[r.width,r.height].map(Math.round).join(); if (k===last && i>3) break; last=k; } return {width:r.width,height:r.height}; };
    const out={lengths:[],hover:{}};
    for (const notchWidth of [120,235,400]) {
      useIsland.setState(s=>({expanded:false,notice:null,hoverEmphasized:false,activityPickerOpen:false,
        settings:{...s.settings,silhouette:'notch',position:{x:1,y:0.5},notchWidth,notchHeight:24}}));
      out.lengths.push({notchWidth, ...(await settle())});
    }
    useIsland.setState({hoverEmphasized:false}); out.hover.rest=await settle();
    useIsland.setState({hoverEmphasized:true}); out.hover.over=await settle();
    useIsland.setState({hoverEmphasized:false});
    return out;
  })()`);
  for (const [i, l] of result.lengths.entries()) {
    assert(
      l.height >= l.notchWidth - 1,
      `Notch fit width ${l.notchWidth} did not set the side strip's length: ${JSON.stringify(l)}`,
    );
    if (i)
      assert(
        l.height > result.lengths[i - 1].height,
        `A wider notch did not lengthen the side strip: ${JSON.stringify(result.lengths)}`,
      );
  }
  assert(
    result.hover.over.height > result.hover.rest.height + 1 && result.hover.over.width >= result.hover.rest.width,
    `The side strip did not swell under the pointer: ${JSON.stringify(result.hover)}`,
  );
  console.log(
    `Side strip length follows Notch fit width (${result.lengths.map((l) => Math.round(l.height)).join(" < ")} px) and swells on hover.`,
  );
}

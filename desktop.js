(() => {
  const $ = selector => document.querySelector(selector);
  const all = selector => [...document.querySelectorAll(selector)];
  const tiles = all(".tile");
  const names = tiles.map(tile => tile.querySelector(".title").textContent);
  const pressed = (el, on) => el.setAttribute("aria-pressed", on);
  let layout, active, space, order, columns, tree, drag, opener;

  function resetWindows() {
    order = [0, 1, 2];
    tree = {axis:"x", children:[0, {axis:"y", children:[1, 2]}]};
    columns = [[0], [1], [2]];
  }

  // Coordinates are percentages of the desktop, including offscreen columns.
  function place(el, x, y, w, h) {
    Object.assign(el.style, {
      left:`calc(${x}% + 4px)`, top:`calc(${y}% + 4px)`,
      width:`calc(${w}% - 8px)`, height:`calc(${h}% - 8px)`
    });
  }
  function split(node, x, y, w, h) {
    if (typeof node === "number") return place(tiles[node], x, y, w, h);
    const dx = node.axis === "x" ? w / 2 : 0;
    const dy = dx ? 0 : h / 2;
    split(node.children[0], x, y, w-dx, h-dy);
    split(node.children[1], x+dx, y+dy, w-dx, h-dy);
  }
  function render() {
    const current = columns.findIndex(col => col.includes(active));
    const offset = Math.max(0, Math.min(current - .5, columns.length - 2));
    if (layout === "Dwindle") split(tree, 0, 0, 100, 100);
    if (layout === "Master") {
      place(tiles[order[0]], 0, 0, 55, 100);
      order.slice(1).forEach((id,i) => place(tiles[id], 55, i*50, 45, 50));
    }
    if (layout === "Scrolling") columns.forEach((col,i) => {
      const h = 100 / col.length;
      col.forEach((id,j) => place(tiles[id], (i-offset)*50, j*h, 50, h));
    });
    $("#tiles").hidden = space !== 0;
    $("#active").textContent = space ? "Desktop" : names[active];
    all("#spaces button").forEach((b,i) => pressed(b, i === space));
    all("#apps button").forEach((b,i) => pressed(b, !space && i === active));
    all("#tiling button").forEach(b => pressed(b, b.textContent === layout));
    tiles.forEach((tile,id) => {
      pressed(tile, id === active);
      const column = columns.findIndex(col => col.includes(id));
      tile.hidden = layout === "Scrolling" && (column + 1 <= offset || column >= offset+2);
      // Keep native tab navigation from scrolling the clipped strip.
      tile.tabIndex = layout === "Scrolling" && id !== active ? -1 : 0;
    });
  }
  function focusApp(id) {
    active = id;
    space = 0;
    render();
  }
  function mapLeaves(node, fn) {
    if (typeof node === "number") return fn(node);
    const children = node.children.map(child => mapLeaves(child, fn)).filter(child => child !== null);
    return children.length === 1 ? children[0] : {axis:node.axis, children};
  }
  function drop(from, to, side) {
    const before = side === "left" || side === "top";
    const horizontal = side === "left" || side === "right";
    const swap = id => id === from ? to : id === to ? from : id;
    if (layout === "Dwindle") {
      if (!side) tree = mapLeaves(tree, swap);
      else {
        tree = mapLeaves(tree, id => id === from ? null : id);
        tree = mapLeaves(tree, id => id !== to ? id : {
          axis:horizontal ? "x" : "y", children:before ? [from,to] : [to,from]
        });
      }
    } else if (layout === "Master") {
      if (!side) order = order.map(swap);
      else {
        order.splice(order.indexOf(from), 1);
        order.splice(order.indexOf(to) + Number(!before), 0, from);
      }
    } else if (!side) columns = columns.map(col => col.map(swap));
    else {
      columns = columns.map(col => col.filter(id => id !== from)).filter(col => col.length);
      const index = columns.findIndex(col => col.includes(to));
      const col = columns[index];
      if (horizontal) columns.splice(index + Number(!before), 0, [from]);
      else col.splice(col.indexOf(to) + Number(!before), 0, from);
    }
    focusApp(from);
  }

  const landing = $("#landing");
  function destination(e) {
    const target = document.elementFromPoint(e.clientX, e.clientY)?.closest(".tile");
    if (!target || tiles[drag.id] === target) return;
    const r = target.getBoundingClientRect();
    const x = (e.clientX-r.left)/r.width, y = (e.clientY-r.top)/r.height;
    const distances = [x, 1-x, y, 1-y];
    const min = Math.min(...distances);
    const side = min < .25 ? ["left","right","top","bottom"][distances.indexOf(min)] : "";
    return {target, side, r};
  }
  function cancelDrag() {
    drag = null;
    landing.hidden = true;
  }
  tiles.forEach((tile,id) => {
    tile.onclick = () => focusApp(id);
    tile.onkeydown = e => {
      if (!["ArrowLeft","ArrowRight"].includes(e.key)) return;
      e.preventDefault();
      const next = (id + (e.key === "ArrowLeft" ? 2 : 1)) % tiles.length;
      if (e.shiftKey) drop(id, next, "");
      else {
        focusApp(next);
        tiles[next].focus({preventScroll:true});
      }
    };
    const title = tile.querySelector(".title");
    title.onpointerdown = e => {
      if (e.button || drag) return;
      title.setPointerCapture(e.pointerId);
      drag = {id, pointer:e.pointerId};
    };
    title.onpointermove = e => {
      if (drag?.pointer !== e.pointerId) return;
      const dest = destination(e);
      if (!dest) { landing.hidden = true; return; }
      const {r,side} = dest;
      const bounds = $("#surface").getBoundingClientRect();
      Object.assign(landing.style, {
        left:r.left-bounds.left+(side==="right"?r.width/2:0)+"px",
        top:r.top-bounds.top+(side==="bottom"?r.height/2:0)+"px",
        width:r.width/(["left","right"].includes(side)?2:1)+"px",
        height:r.height/(["top","bottom"].includes(side)?2:1)+"px"
      });
      landing.firstElementChild.textContent = side ? (layout === "Dwindle" ? "Split" : "Insert") : "Swap";
      landing.hidden = false;
    };
    title.onpointerup = e => {
      if (drag?.pointer !== e.pointerId) return;
      const dest = destination(e);
      if (dest) drop(id, tiles.indexOf(dest.target), dest.side);
      cancelDrag();
    };
    title.onlostpointercapture = cancelDrag;
  });

  function closePanel(restore = false) {
    all("#surface section").forEach(panel => panel.hidden = true);
    all("[data-panel]").forEach(b => b.setAttribute("aria-expanded", false));
    if (restore) opener?.focus({preventScroll:true});
    opener = null;
  }
  all("[data-panel]").forEach(b => {
    const panel = document.getElementById(b.dataset.panel);
    b.setAttribute("aria-controls", panel.id);
    b.onclick = () => {
      const open = panel.hidden;
      closePanel();
      if (!open) return;
      opener = b;
      panel.hidden = false;
      panel.tabIndex = -1;
      all(`[data-panel="${panel.id}"]`).forEach(el => el.setAttribute("aria-expanded", true));
      (panel.querySelector("input,button") || panel).focus({preventScroll:true});
    };
  });
  // A short inward drag on the exposed wallpaper also opens its drawer.
  const surface = $("#surface");
  let edge;
  surface.onpointerdown = e => {
    if (e.target !== surface || e.button || opener) return;
    const r = surface.getBoundingClientRect();
    const panel = e.clientY < r.top + 22 ? "dashboard" :
      e.clientY > r.bottom - 22 ? "launcher" :
      e.clientX > r.right - 22 ? "utilities" : null;
    if (panel) {
      surface.setPointerCapture(e.pointerId);
      edge = {panel, x:e.clientX, y:e.clientY, pointer:e.pointerId};
    }
  };
  surface.onlostpointercapture = () => { edge = null; };
  surface.onpointerup = e => {
    if (edge?.pointer !== e.pointerId) return;
    const {x,y,panel} = edge;
    const distance = panel === "utilities" ? x-e.clientX :
      panel === "launcher" ? y-e.clientY : e.clientY-y;
    if (distance > 24) {
      // Consume the click generated by pointer capture before opening the drawer.
      surface.addEventListener("click", event => {
        event.stopPropagation();
        $(`#edges [data-panel="${panel}"]`).click();
      }, {once:true});
    }
  };
  document.addEventListener("click", e => {
    if (!e.target.closest("#surface section,[data-panel]")) closePanel();
  });
  document.addEventListener("keydown", e => {
    if (e.key === "Escape") { cancelDrag(); closePanel(true); }
  });
  function button(parent, label, action) {
    const b = document.createElement("button");
    b.textContent = label;
    b.onclick = action;
    $(parent).append(b);
    return b;
  }
  names.forEach((name,id) => {
    const launch = () => {
      closePanel();
      focusApp(id);
      tiles[id].focus({preventScroll:true});
    };
    const app = button("#apps", ["▧",">_","♫"][id], launch);
    app.title = name;
    app.setAttribute("aria-label", name);
    button("#results", name, launch);
  });
  const search = $("#launcher input");
  search.oninput = () => {
    const results = all("#results button");
    results.forEach(b => b.hidden = !b.textContent.toLowerCase().includes(search.value.trim().toLowerCase()));
    $("#empty").hidden = results.some(b => !b.hidden);
  };
  search.onkeydown = e => {
    if (e.key === "Enter") $("#results button:not([hidden])")?.click();
  };
  const views = {
    Dashboard:"Friday, June 12 · 11:00 Design review",
    Media:"Nightfall · Orion · 1:42 / 4:03",
    Performance:"CPU 12% · GPU 8% · RAM 6 / 16 GB",
    Weather:"18°C · Clear skies"
  };
  Object.entries(views).forEach(([name,text]) => button("#tabs", name, () => {
    all("#tabs button").forEach(b => pressed(b, b.textContent === name));
    $("#view").textContent = text;
  }));
  $("#clear").onclick = () => {
    $("#notice").textContent = "No notifications";
    $("#clear").hidden = true;
  };
  all("#spaces button").forEach((b,i) => b.onclick = () => { space = i; render(); });
  all("#tiling button").forEach(b => b.onclick = () => {
    layout = b.textContent;
    focusApp(active);
  });
  $("#reset").onclick = () => {
    closePanel();
    resetWindows();
    layout = "Dwindle";
    search.value = "";
    search.oninput();
    $("#tabs button").click();
    $("#utilities input").value = 65;
    $("#utilities input[type=checkbox]").checked = false;
    $("#notice").textContent = "Photos · Import complete";
    $("#clear").hidden = false;
    focusApp(0);
  };
  $("#reset").onclick();
})();

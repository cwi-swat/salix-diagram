/**
 * Client side of the Salix diagram editor (see salix/diagram/Diagram.rsc).
 *
 * Copyright (c) Tijs van der Storm <Centrum Wiskunde & Informatica>.
 * All rights reserved. Licensed under the BSD 2-Clause License.
 *
 * Division of labour: the server renders vertices (with positions and
 * sizes), edges (endpoints, style, labels), and owns all state. This
 * script handles everything transient:
 *   - drag previews (move, resize, connect), panning and zooming;
 *   - routing edges: clipping them at the vertex shapes, separating
 *     parallel edges, drawing self-loops, and placing labels;
 *   - in-place text editing (contenteditable);
 *   - dropping palette tools onto the canvas.
 * Outcomes are reported by dispatching CustomEvents (dg:*) on the canvas
 * (or on the edited text); Salix listens for them like for any DOM event,
 * and the generic decoder `dgDetail` sends their `detail` to the server.
 */
(function (global) {
	'use strict';

	const DRAG_THRESHOLD = 4;   // px before a press becomes a drag
	const MIN_ZOOM = 0.2, MAX_ZOOM = 4;
	const PARALLEL_GAP = 28;    // distance between parallel edges
	const VIEW_COMMIT_DELAY = 250;

	let drag = null;      // current pointer interaction
	let toolDrag = null;  // palette tool being dragged (HTML5 dnd)

	/*
	 * Utilities
	 */

	function fire(el, name, detail) {
		el.dispatchEvent(new CustomEvent(name, {detail: detail, bubbles: false}));
	}

	function closest(el, sel) {
		return el && el.closest ? el.closest(sel) : null;
	}

	function canvasOf(el) {
		return closest(el, 'svg.dg-canvas');
	}

	function canvasById(id) {
		return document.querySelector('svg.dg-canvas[data-diagram="' + CSS.escape(id) + '"]');
	}

	function viewport(svg) {
		return svg.querySelector('g.dg-viewport');
	}

	function itemById(svg, id) {
		const q = CSS.escape(id);
		return svg.querySelector('g.dg-node[data-id="' + q + '"], g.dg-edge[data-id="' + q + '"]');
	}

	function selectedItems(svg) {
		return Array.from(svg.querySelectorAll('g.dg-node[data-selected="true"], g.dg-edge[data-selected="true"]'));
	}

	// client coordinates to diagram coordinates
	function toDiagram(svg, clientX, clientY) {
		const m = viewport(svg).getScreenCTM();
		if (!m) {
			return {x: 0, y: 0};
		}
		const p = new DOMPoint(clientX, clientY).matrixTransform(m.inverse());
		return {x: p.x, y: p.y};
	}

	function snapTo(svg, v) {
		const s = +svg.dataset.snap || 0;
		return s > 0 ? Math.round(v / s) * s : v;
	}

	function fmt(n) {
		return Math.round(n * 10) / 10;
	}

	/*
	 * Geometry
	 */

	function box(n) {
		const off = n.__dgOff || {dx: 0, dy: 0};
		return {
			x: +n.dataset.x + off.dx, y: +n.dataset.y + off.dy,
			w: +n.dataset.w, h: +n.dataset.h,
			clip: n.dataset.clip || 'rect'
		};
	}

	function center(b) {
		return {x: b.x + b.w / 2, y: b.y + b.h / 2};
	}

	// the point where the ray from the center of b towards p leaves the shape
	function boundary(b, p) {
		const c = center(b);
		const vx = p.x - c.x, vy = p.y - c.y;
		const rx = Math.max(b.w / 2, 0.5), ry = Math.max(b.h / 2, 0.5);
		if (Math.abs(vx) < 1e-6 && Math.abs(vy) < 1e-6) {
			return c;
		}
		let t;
		if (b.clip === 'ellipse') {
			t = 1 / Math.sqrt((vx * vx) / (rx * rx) + (vy * vy) / (ry * ry));
		}
		else if (b.clip === 'diamond') {
			t = 1 / (Math.abs(vx) / rx + Math.abs(vy) / ry);
		}
		else {
			t = Math.min(Math.abs(vx) > 1e-6 ? rx / Math.abs(vx) : Infinity,
			             Math.abs(vy) > 1e-6 ? ry / Math.abs(vy) : Infinity);
		}
		return {x: c.x + vx * t, y: c.y + vy * t};
	}

	/*
	 * Edge routing
	 */

	function layoutEdges(svg, cheap) {
		const nodes = {};
		svg.querySelectorAll('g.dg-node').forEach(n => { nodes[n.dataset.id] = n; });
		const groups = new Map();
		svg.querySelectorAll('g.dg-edge').forEach(e => {
			const s = e.dataset.src, t = e.dataset.tgt;
			const key = s <= t ? s + '\u0000' + t : t + '\u0000' + s;
			if (!groups.has(key)) {
				groups.set(key, []);
			}
			groups.get(key).push(e);
		});
		groups.forEach(list => {
			list.forEach((e, i) => {
				const s = nodes[e.dataset.src], t = nodes[e.dataset.tgt];
				if (!s || !t) {
					e.style.display = 'none';
					return;
				}
				e.style.display = '';
				if (s === t) {
					layoutLoop(e, box(s), i, cheap);
				}
				else {
					// offsets are measured in the frame of the (src <= tgt) direction,
					// so that edges in opposite directions do not overlap either.
					const off = (i - (list.length - 1) / 2) * PARALLEL_GAP;
					const sign = e.dataset.src <= e.dataset.tgt ? 1 : -1;
					layoutLink(e, box(s), box(t), off * sign, cheap);
				}
			});
		});
	}

	function layoutLink(e, S, T, off, cheap) {
		const a = center(S), b = center(T);
		const dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1;
		let d, mid;
		if (Math.abs(off) < 0.5) {
			const p0 = boundary(S, b), p1 = boundary(T, a);
			d = 'M' + fmt(p0.x) + ',' + fmt(p0.y) + ' L' + fmt(p1.x) + ',' + fmt(p1.y);
			mid = {x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2};
		}
		else {
			const nx = -dy / len, ny = dx / len;
			// the apex of a quadratic curve is halfway its control point
			const c = {x: (a.x + b.x) / 2 + nx * off * 2, y: (a.y + b.y) / 2 + ny * off * 2};
			const p0 = boundary(S, c), p1 = boundary(T, c);
			d = 'M' + fmt(p0.x) + ',' + fmt(p0.y) + ' Q' + fmt(c.x) + ',' + fmt(c.y) + ' ' + fmt(p1.x) + ',' + fmt(p1.y);
			mid = {x: 0.25 * p0.x + 0.5 * c.x + 0.25 * p1.x, y: 0.25 * p0.y + 0.5 * c.y + 0.25 * p1.y};
		}
		setPath(e, d);
		placeLabel(e, mid, cheap);
	}

	function layoutLoop(e, S, i, cheap) {
		const k = 40 * (1 + i * 0.6);
		const c = center(S);
		const p0 = boundary(S, {x: c.x + S.w * 0.25, y: S.y});
		const p1 = boundary(S, {x: S.x + S.w, y: c.y - S.h * 0.25});
		const c1 = {x: p0.x, y: p0.y - k}, c2 = {x: p1.x + k, y: p1.y};
		const d = 'M' + fmt(p0.x) + ',' + fmt(p0.y) + ' C' + fmt(c1.x) + ',' + fmt(c1.y) + ' '
			+ fmt(c2.x) + ',' + fmt(c2.y) + ' ' + fmt(p1.x) + ',' + fmt(p1.y);
		setPath(e, d);
		placeLabel(e, {x: (p0.x + 3 * c1.x + 3 * c2.x + p1.x) / 8, y: (p0.y + 3 * c1.y + 3 * c2.y + p1.y) / 8}, cheap);
	}

	function setPath(e, d) {
		e.querySelectorAll('path.dg-edge-line, path.dg-edge-hit').forEach(p => p.setAttribute('d', d));
	}

	// center the label's foreignObject on mid, sized to its content;
	// when cheap (while dragging), reuse the last measurement.
	function placeLabel(e, mid, cheap) {
		const fo = e.querySelector('foreignObject.dg-edge-label-fo');
		const inner = fo && fo.firstElementChild;
		if (!inner) {
			return;
		}
		let size = fo.__dgSize;
		if (!cheap || !size) {
			fo.setAttribute('width', 1000);
			fo.setAttribute('height', 400);
			size = fo.__dgSize = {w: Math.ceil(inner.offsetWidth) + 2, h: Math.ceil(inner.offsetHeight) + 2};
		}
		fo.setAttribute('x', fmt(mid.x - size.w / 2));
		fo.setAttribute('y', fmt(mid.y - size.h / 2));
		fo.setAttribute('width', size.w);
		fo.setAttribute('height', size.h);
	}

	/*
	 * Viewport (pan/zoom); local until committed with dg:view.
	 */

	function serverView(svg) {
		return {x: +svg.dataset.panX || 0, y: +svg.dataset.panY || 0, z: +svg.dataset.zoom || 1, pending: false};
	}

	function view(svg) {
		if (!svg.__dgView) {
			svg.__dgView = serverView(svg);
		}
		return svg.__dgView;
	}

	function applyView(svg) {
		const v = view(svg);
		viewport(svg).setAttribute('transform', 'translate(' + fmt(v.x) + ',' + fmt(v.y) + ') scale(' + v.z + ')');
	}

	function commitView(svg, delay) {
		const v = view(svg);
		v.pending = true;
		clearTimeout(svg.__dgViewTimer);
		svg.__dgViewTimer = setTimeout(() => {
			fire(svg, 'dg:view', {x: Math.round(v.x), y: Math.round(v.y), zoom: Math.round(v.z * 1000) / 1000});
		}, delay);
	}

	// zoom by factor f around (sx, sy), in canvas pixels
	function zoomAt(svg, sx, sy, f) {
		const v = view(svg);
		const z = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, v.z * f));
		const k = z / v.z;
		v.x = sx - (sx - v.x) * k;
		v.y = sy - (sy - v.y) * k;
		v.z = z;
		applyView(svg);
	}

	function zoomCentered(svg, f) {
		const r = svg.getBoundingClientRect();
		zoomAt(svg, r.width / 2, r.height / 2, f);
		commitView(svg, 0);
	}

	function fit(svg) {
		const nodes = Array.from(svg.querySelectorAll('g.dg-node')).map(box);
		if (nodes.length === 0) {
			return;
		}
		const x0 = Math.min(...nodes.map(b => b.x)), y0 = Math.min(...nodes.map(b => b.y));
		const x1 = Math.max(...nodes.map(b => b.x + b.w)), y1 = Math.max(...nodes.map(b => b.y + b.h));
		const r = svg.getBoundingClientRect(), pad = 40;
		const z = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM,
			Math.min(r.width / (x1 - x0 + 2 * pad), r.height / (y1 - y0 + 2 * pad), 1.5)));
		const v = view(svg);
		v.z = z;
		v.x = (r.width - (x1 - x0) * z) / 2 - x0 * z;
		v.y = (r.height - (y1 - y0) * z) / 2 - y0 * z;
		applyView(svg);
		commitView(svg, 0);
	}

	/*
	 * In-place text editing
	 */

	function isEditing(el) {
		const t = closest(el, '.dg-text');
		return !!(t && t.isContentEditable);
	}

	function beginEdit(el) {
		if (el.isContentEditable) {
			return;
		}
		el.__dgOrig = el.textContent;
		el.setAttribute('contenteditable', 'plaintext-only');
		if (!el.isContentEditable) {
			el.setAttribute('contenteditable', 'true');
		}
		el.classList.add('dg-editing');
		el.focus();
		const range = document.createRange();
		range.selectNodeContents(el);
		const sel = window.getSelection();
		sel.removeAllRanges();
		sel.addRange(range);
	}

	function endEdit(el) {
		const cancel = el.__dgCancel;
		el.__dgCancel = false;
		const original = el.dgText !== undefined ? el.dgText : el.__dgOrig;
		let text = el.innerText.replace(/\r/g, '');
		el.removeAttribute('contenteditable');
		el.classList.remove('dg-editing');
		if (el.dataset.multiline === 'true') {
			text = text.replace(/\n$/, '');
		}
		else {
			text = text.replace(/\s*\n\s*/g, ' ').trim();
		}
		if (cancel) {
			el.textContent = original;
		}
		else {
			el.textContent = text;
			if (text !== original) {
				fire(el, 'dg:commit', {text: text});
			}
		}
		const sel = window.getSelection();
		if (sel) {
			sel.removeAllRanges();
		}
		const svg = canvasOf(el);
		if (svg) {
			layoutEdges(svg);
		}
	}

	function stopEditing(el, cancel) {
		el.__dgCancel = cancel;
		const svg = canvasOf(el);
		if (svg) {
			svg.focus({preventScroll: true}); // blurs el, which ends editing
		}
		else {
			el.blur();
		}
	}

	/*
	 * Pointer interaction
	 */

	function onPointerDown(ev) {
		if (ev.button !== 0) {
			return;
		}
		const t = ev.target;
		const svg = canvasOf(t);
		if (!svg || isEditing(t) || closest(t, 'input, textarea, select, button, a, [data-dg-nodrag]')) {
			return;
		}
		const node = closest(t, 'g.dg-node');
		const edge = closest(t, 'g.dg-edge');
		const base = {
			svg: svg, startX: ev.clientX, startY: ev.clientY,
			start: toDiagram(svg, ev.clientX, ev.clientY), moved: false,
			extend: ev.shiftKey || ev.metaKey || ev.ctrlKey
		};
		if (node && closest(t, '.dg-port')) {
			ev.preventDefault();
			const line = document.createElementNS('http://www.w3.org/2000/svg', 'path');
			line.setAttribute('class', 'dg-temp-edge');
			viewport(svg).appendChild(line);
			drag = Object.assign(base, {kind: 'connect', node: node, line: line, target: null});
		}
		else if (node && closest(t, '.dg-resize')) {
			ev.preventDefault();
			const b = box(node);
			const preview = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
			preview.setAttribute('class', 'dg-resize-preview');
			preview.setAttribute('width', b.w);
			preview.setAttribute('height', b.h);
			node.appendChild(preview);
			drag = Object.assign(base, {kind: 'resize', node: node, b: b, preview: preview, size: null});
		}
		else if (node) {
			let group = node.dataset.selected === 'true'
				? Array.from(svg.querySelectorAll('g.dg-node[data-selected="true"]'))
				: [node];
			group = group.filter(n => n.dataset.movable !== 'false');
			drag = Object.assign(base, {kind: 'move', node: node, group: group, origin: group.map(box)});
		}
		else if (edge) {
			drag = Object.assign(base, {kind: 'edge', edge: edge});
		}
		else {
			const v = view(svg);
			v.pending = true; // don't let renders reset the view while panning
			drag = Object.assign(base, {kind: 'pan', v0: {x: v.x, y: v.y}});
		}
	}

	function onPointerMove(ev) {
		if (!drag) {
			return;
		}
		const dxc = ev.clientX - drag.startX, dyc = ev.clientY - drag.startY;
		if (!drag.moved && Math.hypot(dxc, dyc) < DRAG_THRESHOLD) {
			return;
		}
		drag.moved = true;
		const svg = drag.svg;
		const p = toDiagram(svg, ev.clientX, ev.clientY);
		switch (drag.kind) {
		case 'move': {
			if (drag.group.length === 0) {
				break;
			}
			const lead = drag.origin[Math.max(0, drag.group.indexOf(drag.node))];
			const dx = snapTo(svg, lead.x + p.x - drag.start.x) - lead.x;
			const dy = snapTo(svg, lead.y + p.y - drag.start.y) - lead.y;
			drag.group.forEach(n => {
				n.__dgOff = {dx: dx, dy: dy};
				const b = box(n);
				n.setAttribute('transform', 'translate(' + fmt(b.x) + ',' + fmt(b.y) + ')');
				n.classList.add('dg-dragging');
			});
			layoutEdges(svg, true);
			break;
		}
		case 'resize': {
			const w = Math.max(20, Math.round(snapTo(svg, drag.b.x + drag.b.w + p.x - drag.start.x) - drag.b.x));
			const h = Math.max(20, Math.round(snapTo(svg, drag.b.y + drag.b.h + p.y - drag.start.y) - drag.b.y));
			drag.preview.setAttribute('width', w);
			drag.preview.setAttribute('height', h);
			drag.size = {w: w, h: h};
			break;
		}
		case 'connect': {
			const target = closest(document.elementFromPoint(ev.clientX, ev.clientY), 'g.dg-node');
			const tgt = target && canvasOf(target) === svg ? target : null;
			if (tgt !== drag.target) {
				if (drag.target) {
					drag.target.classList.remove('dg-connect-target');
				}
				if (tgt) {
					tgt.classList.add('dg-connect-target');
				}
				drag.target = tgt;
			}
			const s = boundary(box(drag.node), p);
			drag.line.setAttribute('d', 'M' + fmt(s.x) + ',' + fmt(s.y) + ' L' + fmt(p.x) + ',' + fmt(p.y));
			break;
		}
		case 'pan': {
			const v = view(svg);
			v.x = drag.v0.x + dxc;
			v.y = drag.v0.y + dyc;
			applyView(svg);
			break;
		}
		}
	}

	function onPointerUp(ev) {
		if (!drag) {
			return;
		}
		const d = drag;
		drag = null;
		const svg = d.svg;
		switch (d.kind) {
		case 'move':
			d.group.forEach(n => n.classList.remove('dg-dragging'));
			if (d.moved && d.group.length > 0) {
				fire(svg, 'dg:move', {moves: d.group.map(n => {
					const b = box(n);
					return [n.dataset.id, Math.round(b.x), Math.round(b.y)];
				})});
			}
			else if (!d.moved) {
				fire(svg, 'dg:select', {item: d.node.dataset.id, extend: d.extend});
			}
			break;
		case 'edge':
			if (!d.moved) {
				fire(svg, 'dg:select', {item: d.edge.dataset.id, extend: d.extend});
			}
			break;
		case 'resize':
			d.preview.remove();
			if (d.size) {
				fire(svg, 'dg:resize', {item: d.node.dataset.id, w: d.size.w, h: d.size.h});
			}
			break;
		case 'connect':
			d.line.remove();
			if (d.target) {
				d.target.classList.remove('dg-connect-target');
				fire(svg, 'dg:connect', {src: d.node.dataset.id, tgt: d.target.dataset.id, kind: svg.dataset.edgeKind || ''});
			}
			break;
		case 'pan':
			if (d.moved) {
				commitView(svg, 0);
			}
			else {
				view(svg).pending = false;
				fire(svg, 'dg:select', {item: '', extend: false});
			}
			break;
		}
	}

	function onPointerCancel() {
		if (!drag) {
			return;
		}
		const d = drag;
		drag = null;
		if (d.line) {
			d.line.remove();
		}
		if (d.preview) {
			d.preview.remove();
		}
		if (d.target) {
			d.target.classList.remove('dg-connect-target');
		}
		afterRender();
	}

	function onDoubleClick(ev) {
		const t = ev.target;
		const txt = closest(t, '.dg-text');
		if (txt) {
			ev.preventDefault();
			beginEdit(txt);
			return;
		}
		const svg = canvasOf(t);
		const node = closest(t, 'g.dg-node');
		if (svg && node) {
			fire(svg, 'dg:open', {item: node.dataset.id});
		}
	}

	function onWheel(ev) {
		const svg = canvasOf(ev.target);
		if (!svg || isEditing(ev.target)) {
			return;
		}
		ev.preventDefault();
		const unit = ev.deltaMode === 1 ? 16 : 1;
		const r = svg.getBoundingClientRect();
		if (ev.ctrlKey || ev.metaKey) {
			zoomAt(svg, ev.clientX - r.left, ev.clientY - r.top, Math.exp(-ev.deltaY * unit * 0.01));
		}
		else {
			const v = view(svg);
			v.x -= ev.deltaX * unit;
			v.y -= ev.deltaY * unit;
			applyView(svg);
		}
		commitView(svg, VIEW_COMMIT_DELAY);
	}

	/*
	 * Keyboard
	 */

	function onKeyDown(ev) {
		const t = ev.target;
		if (t.classList && t.classList.contains('dg-text') && t.isContentEditable) {
			if (ev.key === 'Enter' && !(t.dataset.multiline === 'true' && ev.shiftKey)) {
				ev.preventDefault();
				stopEditing(t, false);
			}
			else if (ev.key === 'Escape') {
				ev.preventDefault();
				stopEditing(t, true);
			}
			return;
		}
		if (!(t instanceof SVGSVGElement) || !t.classList.contains('dg-canvas')) {
			return;
		}
		const svg = t;
		const sel = selectedItems(svg);
		switch (ev.key) {
		case 'Delete':
		case 'Backspace':
			if (sel.length > 0) {
				ev.preventDefault();
				fire(svg, 'dg:delete', {ids: sel.map(e => e.dataset.id)});
			}
			break;
		case 'Escape':
			fire(svg, 'dg:select', {item: '', extend: false});
			break;
		case 'Enter':
		case 'F2': {
			const txt = sel.length > 0 ? sel[0].querySelector('.dg-text') : null;
			if (txt) {
				ev.preventDefault();
				beginEdit(txt);
			}
			break;
		}
		case 'ArrowLeft': case 'ArrowRight': case 'ArrowUp': case 'ArrowDown': {
			const nodes = sel.filter(n => n.matches('g.dg-node') && n.dataset.movable !== 'false');
			if (nodes.length === 0) {
				break;
			}
			ev.preventDefault();
			const step = ev.shiftKey ? 10 : (+svg.dataset.snap || 1);
			const dx = ev.key === 'ArrowLeft' ? -step : ev.key === 'ArrowRight' ? step : 0;
			const dy = ev.key === 'ArrowUp' ? -step : ev.key === 'ArrowDown' ? step : 0;
			fire(svg, 'dg:move', {moves: nodes.map(n => [n.dataset.id, +n.dataset.x + dx, +n.dataset.y + dy])});
			break;
		}
		}
	}

	/*
	 * Palette and toolbar
	 */

	function toolInfo(tool) {
		return {kind: tool.dataset.kind, diagram: tool.dataset.diagram, w: +tool.dataset.w || 0, h: +tool.dataset.h || 0};
	}

	function createAt(svg, tool, p) {
		fire(svg, 'dg:create', {
			kind: tool.kind,
			x: Math.round(snapTo(svg, p.x - tool.w / 2)),
			y: Math.round(snapTo(svg, p.y - tool.h / 2))
		});
	}

	function onClick(ev) {
		const action = closest(ev.target, '[data-dg-action]');
		if (action) {
			const svg = canvasById(action.dataset.dgDiagram);
			if (svg) {
				doAction(svg, action.dataset.dgAction);
			}
			return;
		}
		const tool = closest(ev.target, '.dg-node-tool');
		if (tool) {
			const info = toolInfo(tool);
			const svg = canvasById(info.diagram);
			if (svg) {
				const r = svg.getBoundingClientRect();
				const p = toDiagram(svg, r.left + r.width / 2, r.top + r.height / 2);
				// cascade, so that repeated clicks don't stack exactly
				const n = svg.querySelectorAll('g.dg-node').length % 8;
				createAt(svg, info, {x: p.x + n * 16, y: p.y + n * 16});
			}
		}
	}

	function doAction(svg, action) {
		switch (action) {
		case 'zoom-in': zoomCentered(svg, 1.25); break;
		case 'zoom-out': zoomCentered(svg, 0.8); break;
		case 'zoom-reset': zoomCentered(svg, 1 / view(svg).z); break;
		case 'fit': fit(svg); break;
		case 'delete': {
			const sel = selectedItems(svg);
			if (sel.length > 0) {
				fire(svg, 'dg:delete', {ids: sel.map(e => e.dataset.id)});
			}
			break;
		}
		}
	}

	function onDragStart(ev) {
		const tool = closest(ev.target, '.dg-node-tool');
		if (!tool) {
			return;
		}
		toolDrag = toolInfo(tool);
		ev.dataTransfer.setData('text/plain', toolDrag.kind);
		ev.dataTransfer.effectAllowed = 'copy';
	}

	function onDragOver(ev) {
		const svg = toolDrag && canvasOf(ev.target);
		if (svg && svg.dataset.diagram === toolDrag.diagram) {
			ev.preventDefault();
			ev.dataTransfer.dropEffect = 'copy';
		}
	}

	function onDrop(ev) {
		const svg = toolDrag && canvasOf(ev.target);
		if (svg && svg.dataset.diagram === toolDrag.diagram) {
			ev.preventDefault();
			createAt(svg, toolDrag, toDiagram(svg, ev.clientX, ev.clientY));
		}
		toolDrag = null;
	}

	/*
	 * After each Salix render: re-sync transient state with the new DOM.
	 */

	function syncTexts() {
		document.querySelectorAll('.dg-text').forEach(el => {
			// if the server did not accept an edit, its vdom (and hence the
			// patch) did not change, so restore the text it last sent.
			if (!el.isContentEditable && el.dgText !== undefined && el.textContent !== el.dgText) {
				el.textContent = el.dgText;
			}
		});
	}

	function near(a, b) {
		return Math.abs(a.x - b.x) <= 1 && Math.abs(a.y - b.y) <= 1 && Math.abs(a.z - b.z) < 0.002;
	}

	function autoEdit(svg) {
		const token = svg.dataset.editToken;
		if (svg.__dgEditToken === undefined) {
			svg.__dgEditToken = token; // initial page load: no request
			return;
		}
		if (token === svg.__dgEditToken) {
			return;
		}
		svg.__dgEditToken = token;
		const item = itemById(svg, svg.dataset.editItem || '');
		const txt = item && item.querySelector('.dg-text');
		if (txt) {
			beginEdit(txt);
		}
	}

	function afterRender() {
		syncTexts();
		document.querySelectorAll('svg.dg-canvas').forEach(svg => {
			const dragging = drag && drag.svg === svg && drag.group ? drag.group : [];
			svg.querySelectorAll('g.dg-node').forEach(n => {
				if (dragging.indexOf(n) >= 0) {
					return;
				}
				n.__dgOff = null;
				n.setAttribute('transform', 'translate(' + n.dataset.x + ',' + n.dataset.y + ')');
			});
			const server = serverView(svg);
			const local = svg.__dgView;
			const panning = drag && drag.svg === svg && drag.kind === 'pan';
			if (local && local.pending && !panning && near(local, server)) {
				local.pending = false;
			}
			if (!local || !local.pending) {
				svg.__dgView = server;
			}
			applyView(svg);
			layoutEdges(svg);
			autoEdit(svg);
		});
	}

	function install(salix) {
		salix.Decoders.dgDetail = function () {
			return function (e) {
				return Object.assign({type: 'json'}, e.detail || {});
			};
		};
		const render = salix.render.bind(salix);
		salix.render = function (patch) {
			render(patch);
			afterRender();
		};
	}

	document.addEventListener('pointerdown', onPointerDown);
	document.addEventListener('pointermove', onPointerMove);
	document.addEventListener('pointerup', onPointerUp);
	document.addEventListener('pointercancel', onPointerCancel);
	document.addEventListener('dblclick', onDoubleClick);
	document.addEventListener('wheel', onWheel, {passive: false});
	document.addEventListener('keydown', onKeyDown);
	document.addEventListener('click', onClick);
	document.addEventListener('dragstart', onDragStart);
	document.addEventListener('dragover', onDragOver);
	document.addEventListener('drop', onDrop);
	document.addEventListener('dragend', () => { toolDrag = null; });
	document.addEventListener('focusout', ev => {
		const el = ev.target;
		if (el.classList && el.classList.contains('dg-text') && el.isContentEditable) {
			endEdit(el);
		}
	});
	document.addEventListener('input', ev => {
		const svg = isEditing(ev.target) && canvasOf(ev.target);
		if (svg) {
			layoutEdges(svg);
		}
	});
	document.addEventListener('paste', ev => {
		// keep pasted text plain where 'plaintext-only' is not supported
		const t = closest(ev.target, '.dg-text');
		if (t && t.getAttribute('contenteditable') === 'true') {
			ev.preventDefault();
			document.execCommand('insertText', false, ev.clipboardData.getData('text/plain'));
		}
	});
	if (document.fonts && document.fonts.ready) {
		document.fonts.ready.then(() => document.querySelectorAll('svg.dg-canvas').forEach(svg => layoutEdges(svg)));
	}

	global.SalixDiagram = {install: install, layoutEdges: layoutEdges};

})(window);

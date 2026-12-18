function sizeFactor(size) {
  return size === "large" ? 2 : size === "medium" ? 1.5 : 1;
}

function validAddress(address) { return /^0x[0-9a-f]+$/i.test(String(address || "")); }

function columnKey(column) { return String(column.columnId || column.address || ""); }

function members(column) {
  if (!column) return [];
  if (Array.isArray(column.members)) return column.members;
  return [column];
}

function containsAddress(column, address) {
  return members(column).some(function(member) { return member.address === address; });
}

// A new or reordered column starts a new layout. Plain removals and
// updates to the active member of a stack preserve the remaining order.
function keepsCloseOrder(previous, next) {
  var i = 0;
  for (var j = 0; j < next.length; j++) {
    var key = columnKey(next[j]);
    while (i < previous.length && columnKey(previous[i]) !== key) i++;
    if (i === previous.length) return false;
    i++;
  }
  return true;
}

// At the trailing end, keep the rightmost target in place while there
// is still room to shift. Ignore slots vacated by earlier middle closes.
function closeAtEnd(slots, natural, offset, viewport, gap) {
  var n = natural.length;
  var widths = slots.widths.slice(1, n + 1);
  var span = (n - 1) * gap, normalSpan = span;
  for (var i = 0; i < n; i++) {
    span += widths[i];
    normalSpan += natural[i];
  }
  var next = slots.inset - offset + slots.widths[0] + gap;
  var right = next + span;
  var centeredRight = (viewport + normalSpan) / 2;
  // Resume natural widths once the centered row fits behind the old edge.
  // Never expose a second predecessor inside the old last tile's hit box.
  if (normalSpan <= viewport && (n === 1 || (centeredRight <= right &&
      centeredRight - natural[n - 1] - gap <= right - widths[n - 1]))) {
    return {widths: natural, inset: (viewport - normalSpan) / 2, offset: 0};
  }
  var room = viewport - span;
  var origin = Math.min(next, room < 0 ? room : room / 2);
  return {widths: widths, inset: Math.max(0, origin), offset: Math.max(0, -origin)};
}

function widthRatio(value) {
  var ratio = Number(value);
  return isFinite(ratio) && ratio > 0 ? Math.min(0.85, ratio) : 0.85;
}

// Resolve an insertion boundary against stable identities. Keeping the source
// in the preview row avoids changing the pointer's coordinates mid-drag.
function dropTarget(columns, widths, gap, source, point) {
  if (columns.length < 2 || !isFinite(point)) return null;
  // Floating tiles occupy visual space but have no native insertion index.
  // Compare ranks among tiled columns only, retaining pixel positions for paint.
  var tiled = [], position = 0, sourceIndex = -1, boundary = -1;
  for (var i = 0; i < columns.length; i++) {
    if (!columns[i].floating) {
      if (containsAddress(columns[i], source)) sourceIndex = tiled.length;
      if (boundary < 0 && point < position + widths[i] / 2) boundary = tiled.length;
      tiled.push({address: columns[i].address, start: position, end: position + widths[i]});
    }
    position += widths[i] + gap;
  }
  if (sourceIndex < 0 || tiled.length < 2) return null;
  var after = boundary < 0;
  if (after) boundary = tiled.length;
  var target = tiled[after ? boundary - 1 : boundary];
  var changed = boundary !== sourceIndex && boundary !== sourceIndex + 1;
  var marker = after ? target.end + gap / 2 : Math.max(0, target.start - gap / 2);
  return {address: target.address, side: after ? "after" : "before", changed: changed, position: marker, boundary: boundary};
}

function clampOffset(offset, contentWidth, viewportWidth) {
  return Math.max(0, Math.min(offset, Math.max(0, contentWidth - viewportWidth)));
}

function revealOffset(offset, viewportWidth, start, width, contentWidth) {
  // In a narrow strip a large column cannot fit in full. Center its icon
  // instead of exposing only the padding at the right edge of its tile.
  if (width > viewportWidth) return clampOffset(start + (width - viewportWidth) / 2, contentWidth, viewportWidth);
  var next = offset;
  if (start < offset) next = start;
  else if (start + width > offset + viewportWidth) next = start + width - viewportWidth;
  return clampOffset(next, contentWidth, viewportWidth);
}

// Keep horizontal touchpad events in their native direction; a vertical wheel
// moves the strip left on up and right on down. Pixel deltas remain continuous.
function wheelStep(pixelX, pixelY, angleX, angleY, inverted, mouse, step) {
  var horizontal = Math.abs(pixelX) > Math.abs(pixelY) ||
    (!pixelX && !pixelY && Math.abs(angleX) > Math.abs(angleY));
  if (horizontal) return pixelX ? -pixelX : -angleX / 120 * step;
  var delta = pixelY ? -pixelY : -angleY / 120 * step;
  return mouse && inverted ? -delta : delta;
}

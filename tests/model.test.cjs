const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const model = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../plugin/Model.js'), 'utf8'), model);

// Every insertion gap maps to an addressed move. Removing and reinserting the
// source must preserve all other windows' relative order, including uneven
// column sizes and the two boundaries immediately surrounding the source.
const columns = ['0x1', '0x2', '0x3', '0x4'].map(address => ({address}));
const widths = [30, 44, 58, 30];
const gap = 4;
const points = [-20, 32, 80, 142, 190];
let cases = 0;
for (let sourceIndex = 0; sourceIndex < columns.length; sourceIndex++) {
  const source = columns[sourceIndex].address;
  for (let boundary = 0; boundary <= columns.length; boundary++) {
    const drop = model.dropTarget(columns, widths, gap, source, points[boundary]);
    assert.equal(drop.boundary, boundary);
    assert.equal(drop.changed, boundary !== sourceIndex && boundary !== sourceIndex + 1);
    assert.equal(drop.address, columns[Math.min(boundary, columns.length - 1)].address);
    assert.equal(drop.side, boundary < columns.length ? 'before' : 'after');
    if (drop.changed) {
      const other = columns.map(c => c.address).filter(address => address !== source);
      const targetIndex = other.indexOf(drop.address);
      assert.notEqual(targetIndex, -1, 'changed move must target a different column');
      const actual = [...other];
      actual.splice(targetIndex + (drop.side === 'after' ? 1 : 0), 0, source);
      const expected = columns.map(c => c.address);
      expected.splice(sourceIndex, 1);
      expected.splice(boundary - (sourceIndex < boundary ? 1 : 0), 0, source);
      assert.deepEqual(actual, expected);
      assert.deepEqual(actual.filter(address => address !== source), other);
    }
    cases++;
  }
}
assert.equal(model.dropTarget([], [], gap, '0x1', 0), null);
assert.equal(model.dropTarget(columns.slice(0, 1), [30], gap, '0x1', 10), null);
assert.equal(model.dropTarget(columns, widths, gap, '0xdead', 10), null);
assert.equal(model.dropTarget(columns, widths, gap, '0x1', NaN), null);

// Floating entries take up strip pixels without occupying an insertion slot.
const mixed = columns.map((column, index) => ({...column, floating: index % 2 === 1}));
assert.equal(model.dropTarget(mixed, widths, gap, '0x2', 0), null);
assert.equal(model.dropTarget(mixed.slice(0, 2), widths, gap, '0x1', 100), null);
const acrossFloat = model.dropTarget(mixed, widths, gap, '0x1', 62);
assert.equal(acrossFloat.changed, false);
assert.equal(acrossFloat.address, '0x3');
assert.equal(acrossFloat.position, 80);
const atEnd = model.dropTarget(mixed, widths, gap, '0x1', 180);
assert.equal(atEnd.changed, true);
assert.equal(atEnd.address, '0x3');
assert.equal(atEnd.side, 'after');
assert.equal(atEnd.position, 142);
const atStart = model.dropTarget(mixed, widths, gap, '0x3', 0);
assert.equal(atStart.address, '0x1');
assert.equal(atStart.side, 'before');
assert.equal(atStart.position, 0);
assert.equal(atStart.changed, true);

// The pressed member may cease to represent its column before drag starts.
// It still owns the same source column; destinations use live representatives.
const stacked = [
  {columnId: 'one', address: '0xb', members: [{address: '0xa'}, {address: '0xb'}]},
  {columnId: 'two', address: '0xc', members: [{address: '0xc'}]},
];
const stackDrop = model.dropTarget(stacked, [40, 40], gap, '0xa', 90);
assert.equal(stackDrop.changed, true);
assert.equal(stackDrop.address, '0xc');
assert.equal(stackDrop.side, 'after');
assert.equal(model.columnKey(stacked[0]), model.columnKey({...stacked[0], address: '0xa'}));
assert.equal(model.columnKey({address: '0xa'}), '0xa', 'legacy snapshots retain address identity');

// Saved proportional widths tolerate malformed/old preferences and obey the
// agreed 85% maximum without introducing a hardcoded pixel limit.
for (const invalid of [undefined, null, '', 'bad', -1, 0, Infinity, NaN])
  assert.equal(model.widthRatio(invalid), 0.85);
assert.equal(model.widthRatio('0.62'), 0.62);
assert.equal(model.widthRatio(0.01), 0.01);
assert.equal(model.widthRatio(1), 0.85);
assert.equal(model.widthRatio(5), 0.85);

// Strip scrolling stays within its own viewport, and focus reveal makes only
// the smallest necessary adjustment. None of these helpers moves the desktop.
assert.equal(model.clampOffset(-20, 400, 200), 0);
assert.equal(model.clampOffset(240, 400, 200), 200);
assert.equal(model.clampOffset(20, 100, 200), 0);
assert.equal(model.revealOffset(80, 100, 90, 30, 400), 80);
assert.equal(model.revealOffset(80, 100, 40, 30, 400), 40);
assert.equal(model.revealOffset(80, 100, 160, 40, 400), 100);
assert.equal(model.revealOffset(0, 30, 60, 60, 400), 75);
assert.equal(model.revealOffset(150, 30, 60, 60, 400), 75);
assert.equal(model.wheelStep(20, 0, 0, 0, false, false, 48), -20);
assert.equal(model.wheelStep(0, 0, 0, 120, false, true, 48), -48);
assert.equal(model.wheelStep(0, 0, 0, -120, false, true, 48), 48);
assert.equal(model.wheelStep(0, 0, 0, 120, true, true, 48), 48);
console.log(`Layout model contracts passed (${cases} insertion cases plus widths/scrolling)`);

// Confirmed removals keep slot geometry. A new/reordered column invalidates
// it. Changing a stack representative leaves the column identity intact.
assert.equal(model.keepsCloseOrder(columns, [columns[0], columns[3]]), true);
assert.equal(model.keepsCloseOrder(columns, columns.slice(1)), true);
assert.equal(model.keepsCloseOrder(columns, [columns[2], columns[0]]), false);
assert.equal(model.keepsCloseOrder(columns, [{address: '0x5'}]), false);
assert.equal(model.keepsCloseOrder(
  [{columnId: 'stack', address: '0x1'}], [{columnId: 'stack', address: '0x2'}]), true);

// Starting at the far right of an overflowing row, the previous app
// inherits the trailing slot. Once the row fits, stop at its center.
for (const viewport of [85, 170, 310, 500]) {
  for (const start of [[40,40,40,40,40,40], [40,59,78,40,59,78], [78,40,78,59,40,40]]) {
    const gap=4, span=ws=>ws.reduce((sum,w)=>sum+w+gap,-gap);
    let slots={widths:start, inset:Math.max(0,(viewport-span(start))/2),
      offset:Math.max(0,span(start)-viewport)};
    for(let count=start.length-1; count>0; --count) {
      const oldRight=slots.inset-slots.offset+span(slots.widths);
      const oldLast=oldRight-slots.widths[count];
      slots=model.closeAtEnd(slots,start.slice(0,count),slots.offset,viewport,gap);
      const length=span(slots.widths), origin=slots.inset-slots.offset;
      assert.equal(slots.widths.length,count);
      assert.ok(origin+length/2<=viewport/2, 'the row cannot drift right of center');
      if(length>viewport) assert.equal(origin+length,viewport);
      if(count>1) assert.ok(origin+length-slots.widths[count-1]-gap<=oldLast,
        'a single close cannot skip the previous app');
      else assert.equal(origin+length/2,viewport/2);
    }
  }
}
// Vacant right-hand slots from early closes must not inflate the strip.
const held=model.closeAtEnd({widths:[40,59,78,40,59],inset:46}, [40,59],0,384,4);
assert.equal(held.inset,90);
assert.deepEqual(Array.from(held.widths),[59,78]);

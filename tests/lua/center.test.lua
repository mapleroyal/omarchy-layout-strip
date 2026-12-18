local Tape = dofile((arg[1] or "backend/") .. "tape.lua")
local Bar = dofile((arg[1] or "backend/") .. "tape-bar.lua")
local m = {name="main", id=0}
local ws = {id=1, monitor=m, tiled_layout="scrolling"}
m.active_workspace = ws
local windows = {}
for i,width in ipairs({.5,.75,.5}) do
  local w = {mapped=true,address="0x"..i,stable_id=i,workspace=ws,fullscreen=0}
  w.layout = {name="scrolling", column={windows={w}, index=i-1,width=width}}
  windows[i]=w
end
local offset, moves = 200, 0
local native = {}
local hl = {plugin={tape=native}}
function hl.get_monitors() return {m} end
function hl.get_active_window() return windows[2] end
function hl.get_workspace_windows(space) assert(space==ws); return windows end
function hl.get_config() return false end
function native.info() return {ok=true, protocolVersion=2, addressedCamera=true, addressedResize=true} end
function native.snapshot(id, monitor)
  assert(id==1 and monitor=="main")
  return {ok=true, width=1200, offset=offset}
end
function native.resize_column() error("centering must not resize") end
function native.pan(delta, exact, id, monitor)
  assert(id==1 and monitor=="main" and exact)
  moves=moves+1
  offset=offset-delta
  return {ok=true}
end
local bar=Bar.new(hl,Tape.new(hl),function() error("must preserve pointer") end)
for i,w in ipairs(windows) do
  local col = w.layout.column
  local original=col.width
  local start = ({0,600,1500})[i]
  for _,d in ipairs({1,-1}) do
    for step=1,3 do
      local response = bar.cycle_window(w.address,1,"main",d)
      assert(response:find('"ok":true',1,true),response)
      assert(col.width==original and not w.floating and col.index==i-1)
      assert(math.abs(offset-(start+(original-1)*600))<.01)
      assert(moves==i, "repeated wheel input must keep the view still")
    end
  end
end
print("Centering preserves size, focus and tiling for either direction, including both edges")

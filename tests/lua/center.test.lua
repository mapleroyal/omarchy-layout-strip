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
local marker
function native.center_column(address,width,id,monitor)
  assert(id==1 and monitor=="main")
  marker = address
  if address then
    local start = 0
    for _,w in ipairs(windows) do
      local col=w.layout.column
      if w.address==address then
        col.width=width
        offset=start+(width-1)*600
        return {ok=true,changed=true}
      end
      start=start+col.width*1200
    end
    error("stale target")
  end
  return {ok=true}
end
function native.pan(delta, exact, id, monitor)
  assert(id==1 and monitor=="main")
  moves=moves+1
  offset=offset-delta
  return {ok=true}
end
local tape=Tape.new(hl)
local bar=Bar.new(hl,tape,function() error("must preserve pointer") end)
local function wheel(i,d,width,expected)
  local w = windows[i]
  local response=bar.cycle_window(w.address,1,"main",d)
  assert(response:find('"ok":true',1,true),response)
  assert(not w.floating and w.layout.column.index==i-1)
  assert(math.abs(w.layout.column.width-width)<.00001)
  assert(math.abs(offset-expected)<.01, ("%f vs %f"):format(offset,expected))
  assert(marker==(d==1 and w.address or nil))
end
-- Idle up is harmless. Down starts at the live width, including custom
-- fractions. Returning to the previous view retains the most recent size.
wheel(2,-1,.75,200)
wheel(2,1,.75,450)
wheel(2,1,.5,300)
wheel(2,1,2/3,400)
wheel(2,1,.75,450)
wheel(2,1,.5,300)
wheel(2,-1,.5,200)
wheel(2,-1,.5,200)
assert(moves==1)
-- Skip duplicate half and two-thirds stops. Keep the left or right edge
-- when the addressed column was previously flush with the viewport.
offset=0
wheel(1,1,.5,-300)
wheel(1,1,2/3,-200)
wheel(1,1,.5,-300)
wheel(1,-1,.5,0)
windows[3].layout.column.width=.667
offset=.667*1200
wheel(3,1,.667,1000.2)
wheel(3,1,.5,900)
wheel(3,1,.667,1000.2)
wheel(3,1,.5,900)
wheel(3,-1,.5,600)
-- A manual centered resize changes the width, leaving the return anchor.
wheel(3,1,.5,900)
native.center_column("0x3",.8,1,"main")
wheel(3,-1,.8,960)
-- A preceding column changes all the content to its right.
wheel(1,1,.5,-300)
wheel(1,1,2/3,-200)
wheel(1,-1,2/3,1160)
-- Explicit navigation ends the session, even at the same camera position.
wheel(1,1,2/3,-200)
tape.invalidate_workspace(1)
assert(marker==nil)
wheel(1,1,2/3,-200)
-- A new window can reuse a closed address but must start its own cycle.
windows[1].stable_id=99
wheel(1,1,2/3,-200)
print("Centered wheel widths, both edges, drag retention, navigation and identity passed")

-- A lone auto-filled window can have a latent half width. Its first
-- downward notch shows that half immediately, even if metadata is unchanged.
tape.invalidate_workspace(1)
windows={windows[1]}
local lone=windows[1]
lone.layout.column.width=.5
offset=0
function hl.get_config(name) return name=="scrolling.fullscreen_on_one_column" end
function native.info() return {ok=true, protocolVersion=2, addressedCamera=true, singleCenter=true} end
local center=native.center_column
function native.center_column(...)
  local result=center(...)
  offset=0 -- Auto-fill owns the viewport, even when the app is narrower.
  return result
end
local function single_step(direction, width, visible)
  wheel(1,direction,width,0)
  local tile=bar.snapshot("main")
  assert(tile:find('"size":"'..visible..'"',1,true),tile)
end
single_step(1,.5,"small")
single_step(1,2/3,"medium")
single_step(1,1,"large")
single_step(1,.5,"small")
native.center_column(lone.address,.73,1,"main")
single_step(-1,.73,"large")
single_step(1,.5,"small")
single_step(-1,.5,"large")
print("Lone window skips full-width entry, cycles and retains the last tiled fraction")

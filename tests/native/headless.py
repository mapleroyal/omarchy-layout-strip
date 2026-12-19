"""Behavioral integration against two outputs in an owned, private compositor.

Never connects to the login compositor. Backend startup failure is a test failure,
not permission to fall back to a visible nested window.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

PARSER = argparse.ArgumentParser(description=__doc__)
PARSER.add_argument('--plugin', required=True, type=Path)
PARSER.add_argument('--output', required=True, type=Path)
PARSER.add_argument('--cycle-bindings', type=Path, help='Read and isolate the Super+O cycle functions from this bindings.lua; never load the full desktop config')
PARSER.add_argument('--baseline-bar', type=Path, help='Optional previous tape-bar.lua for an old/new regression comparison')
PARSER.add_argument('--collections-only', action='store_true', help='Run only floating-window and stacked-column lifecycle checks')
PARSER.add_argument('--parent-display', type=Path, help='Explicit private headless compositor socket; never the login socket')
ARGS = PARSER.parse_args()
if (ARGS.collections_only or ARGS.baseline_bar) and not ARGS.cycle_bindings:
    PARSER.error('--collections-only and --baseline-bar require --cycle-bindings')
REPO = Path(__file__).resolve().parents[2]
OUT = ARGS.output.resolve()
OUT.mkdir(parents=True, exist_ok=True)
runtime = Path(tempfile.mkdtemp(prefix='ls-native-'))
runtime.chmod(0o700)
env = os.environ.copy()
for name in ['WAYLAND_DISPLAY','WAYLAND_SOCKET','HYPRLAND_INSTANCE_SIGNATURE','DISPLAY','I3SOCK','SWAYSOCK']:
    env.pop(name, None)
if ARGS.parent_display:
    parent=ARGS.parent_display.resolve()
    assert parent.is_socket() and parent.is_absolute()
    login_runtime=Path(os.environ.get('XDG_RUNTIME_DIR','/run/user/'+str(os.getuid())))
    assert not parent.is_relative_to(login_runtime), 'Refusing login runtime socket'
    env['WAYLAND_DISPLAY']=str(parent)
env.update(XDG_RUNTIME_DIR=str(runtime), HYPRLAND_NO_CRASHREPORTER='1',
           AQ_DRM_DEVICES='/dev/dri/renderD128', AQ_NO_KMS_REQUIRE='1')
config = OUT / 'hyprland.lua'
config.write_text('''
hl.monitor({output="HEADLESS-1", mode="1440x900@60", position="0x0", scale=1})
hl.monitor({output="HEADLESS-2", mode="1440x900@60", position="1440x0", scale=1})
hl.monitor({output="",disabled=true})
hl.config({general={layout="scrolling",gaps_in=3,gaps_out=6,border_size=2},
 scrolling={column_width=0.5,fullscreen_on_one_column=false,follow_focus=true,focus_fit_method=1},
 input={follow_mouse=0},animations={enabled=false},
 misc={disable_hyprland_logo=true,disable_splash_rendering=true}})
hl.plugin.load('''+json.dumps(str(ARGS.plugin.resolve()))+''')
local Tape = dofile('''+json.dumps(str(REPO/'backend/tape.lua'))+''')
local Bar = dofile('''+json.dumps(str(REPO/'backend/tape-bar.lua'))+''')
local Bootstrap = dofile('''+json.dumps(str(REPO/'backend/tape-bootstrap.lua'))+''')
_testTape = Tape.new(hl)
_testIntegration = Bootstrap.new(hl,_testTape,Bar)
omarchy_tape_bar = _testIntegration.bar
_focusEvents=0
_focusListener=hl.on("window.active",function() _focusEvents=_focusEvents+1 end)
''')
if ARGS.cycle_bindings:
    bindings = ARGS.cycle_bindings.read_text()
    start = bindings.index('local floating_width_cycle_state = {}')
    finish = bindings.index('local function cycle_focused_window_width()', start)
    extracted = OUT / 'window-width-cycle.lua'
    extracted.write_text(bindings[start:finish])
    with config.open('a') as stream:
        stream.write('\ndofile(' + json.dumps(str(extracted)) + ')\n')
compositor = None
clients = []
cases = []

def ctl(*args):
    assert env.get('HYPRLAND_INSTANCE_SIGNATURE')
    assert env['HYPRLAND_INSTANCE_SIGNATURE'] != os.environ.get('HYPRLAND_INSTANCE_SIGNATURE')
    assert Path(env['XDG_RUNTIME_DIR']) == runtime
    completed = subprocess.run(['hyprctl',*args],env=env,capture_output=True,text=True,timeout=10)
    if completed.returncode: raise RuntimeError(completed.stdout+completed.stderr)
    return completed.stdout.strip()

def evaluate(code): return ctl('repl',code)
def reply(expr): return json.loads(evaluate('return '+expr))
def windows(): return {w['title']:w for w in json.loads(ctl('-j','clients'))}
def addr(title): return windows()[title]['address']
def active(): return json.loads(ctl('-j','activewindow')).get('address')
def focus(title): evaluate('return hl.dispatch(hl.dsp.focus({window="address:'+addr(title)+'"}))')
def camera(workspace=1,monitor='HEADLESS-1'):
    context='' if workspace is None else str(workspace)+','+json.dumps(monitor)
    return json.loads(evaluate('local r=hl.plugin.tape.snapshot('+context+''');return string.format('{"ok":%s,"offset":%f,"width":%f}',tostring(r.ok),r.offset or 0,r.width or 0)'''))
def pan_to(offset,workspace=1,monitor='HEADLESS-1'):
    before=camera(workspace,monitor); assert before['ok'],before
    result=evaluate('return hl.plugin.tape.pan('+str(before['offset']-offset)+',true,'+str(workspace)+','+json.dumps(monitor)+').ok')
    assert result=='true',result
    assert abs(camera(workspace,monitor)['offset']-offset)<.1

def wait_for(predicate):
    for _ in range(100):
        if predicate(): return
        time.sleep(.05)
    raise AssertionError('private compositor condition timed out')

def launch(title):
    with (OUT/f'client-{title}.log').open('w') as log:
        clients.append(subprocess.Popen(['foot','--config=/dev/null',f'--app-id=layout-strip-test-{title}',f'--title={title}','/usr/bin/sleep','300'],env=env,stdout=log,stderr=subprocess.STDOUT))
    wait_for(lambda:title in windows())

def geometry(title, workspace, monitor):
    return reply('''(function()
      local s=_testTape.snapshot('''+str(workspace)+','+json.dumps(monitor)+''')
      for _,c in ipairs(s.columns) do
        for _,w in ipairs(c.windows) do
          if w.address=='''+json.dumps(addr(title))+''' then
            return string.format('{"width":%f,"offset":%f,"start":%f,"finish":%f,"fraction":%f}',
              s.width,s.offset,c.start,c.finish,w.layout.column.width)
          end
        end
      end
    end)()''')

def click_fitting(title, expected, label, workspace, monitor, raw_jump=False):
    before=geometry(title,workspace,monitor)
    arguments=json.dumps(addr(title))+','+str(workspace)+','+json.dumps(monitor)
    if raw_jump:
        result=reply('''(function() local r=_testTape.jump('''+arguments+''');
          return string.format('{"ok":%s,"aligned":%s,"changed":%s}',tostring(r.ok),tostring(r.aligned),tostring(r.changed)) end)()''')
    else:
        result=reply('omarchy_tape_bar.focus('+arguments+')')
    assert result['ok'] and result['aligned'],result
    after=geometry(title,workspace,monitor)
    assert abs(after['offset']-expected)<.6,(label,before,after,expected)
    if active()!=addr(title):
        diagnostic={'label':label,'result':result,'windows':windows(),'active':active(),
                    'cursor':ctl('-j','cursorpos')}
        (OUT/'click-diagnostic.json').write_text(json.dumps(diagnostic,indent=2))
        raise AssertionError('click focus mismatch; see '+str(OUT/'click-diagnostic.json'))
    assert active()==addr(title),(label,active(),addr(title))
    client=windows()[title]
    cases.append({'case':label,'title':title,'before':before,'after':after,
                  'expectedOffset':expected,'windowX':client['at'][0],
                  'windowWidth':client['size'][0],
                  'entrypoint':'Tape.jump' if raw_jump else 'bar.focus'})

def check_minimal_clicks(prefix, workspace, fraction):
    monitor='HEADLESS-1'
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="'+monitor+'"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="'+str(workspace)+'"}))')
    for suffix in 'abcd': launch(prefix+suffix)
    middle=geometry(prefix+'b',workspace,monitor)
    right=geometry(prefix+'c',workspace,monitor)
    assert abs(middle['fraction']-fraction)<.00001,middle
    width=middle['width']
    # An interior column fully visible away from either viewport edge must
    # retain the exact camera position when selected.
    pan_to(middle['start']-(width-(middle['finish']-middle['start']))/2,workspace,monitor)
    click_fitting(prefix+'b',camera(workspace,monitor)['offset'],
                  prefix+'_already_visible',workspace,monitor)
    # The right target overlaps the viewport but protrudes by 1/4 viewport.
    pan_to(right['finish']-width-width/4,workspace,monitor)
    click_fitting(prefix+'c',right['finish']-width,
                  prefix+'_right_partial_minimal',workspace,monitor)
    # The left target protrudes by 1/4 viewport on the opposite side.
    pan_to(middle['start']+width/4,workspace,monitor)
    click_fitting(prefix+'b',middle['start'],
                  prefix+'_left_partial_minimal',workspace,monitor)
    # Repeat with a completely offscreen right target.
    pan_to(0,workspace,monitor)
    click_fitting(prefix+'c',right['finish']-width,
                  prefix+'_right_offscreen_minimal',workspace,monitor)

def close_preserving(target,anchor,workspace=1,monitor='HEADLESS-1'):
    before_windows=windows()
    before=before_windows[anchor]['at'][0]
    before_camera=camera(workspace,monitor)
    focused=active()
    result=reply('omarchy_tape_bar.close('+json.dumps(addr(target))+','+str(workspace)+','+json.dumps(monitor)+')')
    assert result['ok'],result
    wait_for(lambda:target not in windows())
    time.sleep(.08)
    after=windows()[anchor]['at'][0]
    if abs(before-after)>2:
        (OUT/'close-diagnostic.json').write_text(json.dumps({'target':target,'anchor':anchor,'before':before_windows,'after':windows(),'cameraBefore':before_camera,'cameraAfter':camera(workspace,monitor)},indent=2))
    assert abs(before-after)<=2,(target,anchor,before,after)
    assert active()==focused,(focused,active())
    cases.append({'case':'close_preserves_anchor','target':target,'anchor':anchor,'before':before,'after':after})

def width_state(target,anchor,workspace=6,monitor='HEADLESS-1'):
    current=windows()
    return {'active':active(),'focusEvents':int(evaluate('return _focusEvents')),
            'cursor':json.loads(ctl('-j','cursorpos')),
            'camera':camera(workspace,monitor),'otherCamera':camera(2,'HEADLESS-2'),
            'target':geometry(target,workspace,monitor),
            'anchor':geometry(anchor,workspace,monitor),
            'anchorPosition':current[anchor]['at'],
            'targetSize':current[target]['size']}

def width_action(expression,target,anchor,label,expected=None,accepted=True):
    before=width_state(target,anchor)
    assert before['active']!=addr(target),(label,'fixture target is focused')
    if expression.startswith('omarchy_tape_bar.'):
        result=reply(expression)
    else:
        result={'ok':evaluate('local r='+expression+'; return r.ok')=='true'}
    # Include deferred refocus/camera handlers in the invariance checks.
    time.sleep(.08)
    after=width_state(target,anchor)
    diagnostic={'case':label,'action':expression,'ok':result,'before':before,'after':after}
    (OUT/'width-last-action.json').write_text(json.dumps(diagnostic,indent=2)+'\n')
    assert result['ok']==accepted,diagnostic
    for field in ['active','focusEvents','cursor','otherCamera']:
        assert after[field]==before[field],(label,field,before[field],after[field])
    if accepted:
        assert abs(after['target']['fraction']-expected)<.00001,diagnostic
        # Check the actual client size delta as well as width metadata. The
        # interior target keeps identical border/gap deductions in each size.
        span=after['target']['finish']-after['target']['start']
        assert abs(span-after['target']['width']*expected)<2,diagnostic
        size_delta=after['targetSize'][0]-before['targetSize'][0]
        expected_delta=before['target']['width']*(expected-before['target']['fraction'])
        assert abs(size_delta-expected_delta)<=2,diagnostic
        assert abs(after['anchorPosition'][0]-before['anchorPosition'][0])<=1,diagnostic
        assert after['anchorPosition'][1]==before['anchorPosition'][1],diagnostic
        anchor_delta=after['anchor']['start']-before['anchor']['start']
        camera_delta=after['camera']['offset']-before['camera']['offset']
        assert abs(camera_delta-anchor_delta)<.6,diagnostic
    else:
        assert after==before,diagnostic
    cases.append(diagnostic)

def check_background_widths():
    workspace,monitor=6,'HEADLESS-1'
    evaluate('hl.config({scrolling={column_width=0.5,fullscreen_on_one_column=false}})')
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="'+monitor+'"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="'+str(workspace)+'"}))')
    for suffix in 'abcde': launch('width'+suffix)
    launch('widthfloater')
    evaluate('return hl.dispatch(hl.dsp.window.float({action="set"}))')
    target,anchor='widthb','widthd'
    arguments=json.dumps(addr(target))+','+str(workspace)+','+json.dumps(monitor)
    # Both the resized predecessor and preserved anchor are interior columns,
    # so first/last-column gap changes cannot mask camera movement.
    for scenario,focused_title in [('tiled_focus',anchor),('cross_monitor','Z'),
                                   ('floating_focus','widthfloater')]:
        focus(focused_title)
        visible=geometry(anchor,workspace,monitor)
        pan_to(visible['start']-(visible['width']-(visible['finish']-visible['start']))/2,
               workspace,monitor)
        time.sleep(.08)
        assert active()==addr(focused_title),(scenario,active(),addr(focused_title))
        initial=geometry(target,workspace,monitor)
        assert abs(initial['fraction']-.5)<.00001,initial
        assert initial['finish']<initial['offset'],initial
        for entrypoint in ['bar','native']:
            for fraction in [.667,1,.5]:
                if entrypoint=='bar':
                    expression='omarchy_tape_bar.cycle_width('+arguments+')'
                else:
                    expression='hl.plugin.tape.resize_column('+json.dumps(addr(target))+','+str(fraction)+','+str(workspace)+','+json.dumps(monitor)+')'
                width_action(expression,target,anchor,
                             'background_width_'+scenario+'_'+entrypoint+'_'+str(fraction),fraction)
    # Reject stale/mismatched addressing at both public layers without even
    # transient focus, cursor, width, or camera changes.
    stale=[('wrong_workspace',addr(target),1,monitor),
           ('wrong_monitor',addr(target),workspace,'HEADLESS-2'),
           ('wrong_address','0x1',workspace,monitor),
           ('floating_target',addr('widthfloater'),workspace,monitor)]
    for label,address,stale_workspace,stale_monitor in stale:
        for entrypoint in ['bar','native']:
            context=str(stale_workspace)+','+json.dumps(stale_monitor)
            expression=('omarchy_tape_bar.cycle_width('+json.dumps(address)+','+context+')'
                        if entrypoint=='bar' else
                        'hl.plugin.tape.resize_column('+json.dumps(address)+',0.667,'+context+')')
            width_action(expression,target,anchor,'reject_width_'+entrypoint+'_'+label,accepted=False)

def check_focused_widths():
    workspace,monitor=6,'HEADLESS-1'
    target='widthc'
    arguments=json.dumps(addr(target))+','+str(workspace)+','+json.dumps(monitor)
    # Start with a half-width focused column against the viewport's right
    # edge. Growing it must shift only the camera enough to show the new width;
    # the subsequent shrink keeps the camera still. Both public entry points
    # retain keyboard focus, focus-event count, cursor and the other monitor.
    for entrypoint in ['bar','native']:
        focus(target)
        initial=geometry(target,workspace,monitor)
        assert abs(initial['fraction']-.5)<.00001,initial
        pan_to(initial['finish']-initial['width'],workspace,monitor)
        time.sleep(.08)
        for fraction in [.667,1,.5]:
            before=width_state(target,target)
            assert before['active']==addr(target),before
            expression=('omarchy_tape_bar.cycle_width('+arguments+')' if entrypoint=='bar' else
                        'hl.plugin.tape.resize_column('+json.dumps(addr(target))+','+str(fraction)+','+
                        str(workspace)+','+json.dumps(monitor)+')')
            result=reply(expression) if entrypoint=='bar' else {
                'ok':evaluate('local r='+expression+'; return r.ok')=='true'}
            time.sleep(.08)
            after=width_state(target,target)
            diagnostic={'case':'focused_width_'+entrypoint+'_'+str(fraction),'before':before,'after':after,'result':result}
            assert result['ok'],diagnostic
            for field in ['active','focusEvents','cursor','otherCamera']:
                assert after[field]==before[field],(field,diagnostic)
            geometry_after=after['target']
            assert abs(geometry_after['fraction']-fraction)<.00001,diagnostic
            assert geometry_after['start']>=geometry_after['offset']-.6,diagnostic
            assert geometry_after['finish']<=geometry_after['offset']+geometry_after['width']+.6,diagnostic
            expected=max(geometry_after['finish']-geometry_after['width'],
                         min(before['camera']['offset'],geometry_after['start']))
            assert abs(after['camera']['offset']-expected)<.6,diagnostic
            # Native layout fit also keeps the actual client box on-screen.
            assert after['anchorPosition'][0]>=0,diagnostic
            assert after['anchorPosition'][0]+after['targetSize'][0]<=1440,diagnostic
            cases.append(diagnostic)

def check_bar_browse_pointer():
    workspace,monitor=6,'HEADLESS-1'
    # Keep the real default enabled for keyboard cursor warping. Bar browsing
    # must suppress it only for its synchronous navigation scope.
    assert evaluate('return hl.get_config("cursor.no_warps")')=='false'
    for scenario,focused_title in [('same_monitor','widtha'),('cross_monitor','Z')]:
        focus(focused_title)
        pan_to(0,workspace,monitor)
        # The private fixture has no shell. The top-right outer gap models
        # blank bar coordinates without placing the cursor over a client.
        evaluate('return hl.dispatch(hl.dsp.cursor.move({x=1438,y=1}))')
        time.sleep(.08)
        cursor=json.loads(ctl('-j','cursorpos'))
        assert cursor=={'x':1438,'y':1},cursor
        assert active()==addr(focused_title),(scenario,active())
        other_camera=camera(2,'HEADLESS-2')
        for step,title in enumerate(['widthc','widthd'],1):
            before=camera(workspace,monitor)
            context={'activeWorkspace':evaluate('return hl.get_active_workspace().id'),
                     'unaddressedCamera':camera(None),'active':active(),
                     'monitors':json.loads(ctl('-j','monitors')),
                     'windows':{name:{key:w[key] for key in ['address','at','size','workspace','monitor']}
                                for name,w in windows().items() if name.startswith('width') or name=='Z'}}
            result=evaluate('return _testIntegration.browse_from_bar("r","'+monitor+'").ok')
            time.sleep(.08)
            after=camera(workspace,monitor)
            diagnostic={'case':'bar_browse_pointer_'+scenario+'_'+str(step),
                        'before':before,'after':after,'context':context,
                        'cursor':json.loads(ctl('-j','cursorpos')),
                        'active':active(),'expectedActive':addr(title),
                        'noWarps':evaluate('return hl.get_config("cursor.no_warps")')}
            (OUT/'bar-browse-last-action.json').write_text(json.dumps(diagnostic,indent=2)+'\n')
            assert result=='true',diagnostic
            assert diagnostic['cursor']==cursor,diagnostic
            assert diagnostic['noWarps']=='false',diagnostic
            assert diagnostic['active']==diagnostic['expectedActive'],diagnostic
            assert abs(after['offset']-step*after['width']/2)<.6,diagnostic
            assert camera(2,'HEADLESS-2')==other_camera,diagnostic
            cases.append(diagnostic)

def check_single_center(viewport):
    # The default column fraction is .667 in this fixture. It must have no
    # effect on the first visible step or the eventual full-width stop.
    args = json.dumps(addr('singleton')) + ',5,"HEADLESS-1"'
    original = windows()['singleton']
    other = windows()['Z']
    focused, cursor = active(), ctl('-j', 'cursorpos')
    for direction, fraction in [(1, .5), (1, 2/3), (1, 1), (1, .5), (-1, 1)]:
        result = reply(f'omarchy_tape_bar.cycle_window({args},{direction})')
        assert result['ok'], result
        time.sleep(.08)
        current = windows()
        client = current['singleton']
        expected = original['size'][0] - viewport * (1 - fraction)
        assert not client['floating'] and abs(client['size'][0] - expected) <= 2, client
        assert abs(client['at'][0] + client['size'][0] / 2 - 720) <= 2, client
        tile = reply('omarchy_tape_bar.snapshot("HEADLESS-1")')['columns'][0]
        assert abs(tile['width'] - fraction) < .00001, tile
        assert current['Z']['size'] == other['size'] and current['Z']['at'] == other['at']
        assert active() == focused and ctl('-j', 'cursorpos') == cursor
    launch('singleton-neighbor')
    g = geometry('singleton', 5, 'HEADLESS-1')
    assert abs(g['fraction'] - .5) < .00001, g
    cases.append({'case': 'single_center_cycle_and_exit_retains_tiled_width', 'geometry': g})

def check_center_cycle():
    monitor = 'HEADLESS-1'
    evaluate('hl.dispatch(hl.dsp.focus({monitor="HEADLESS-1"})); hl.dispatch(hl.dsp.focus({workspace="12"}))')
    for title in ('first-center', 'middle-center', 'last-center'):
        launch(title)
    focus('middle-center')
    for title, widths in [('first-center', [.5, 2/3, .5, 2/3]), ('last-center', [.73, .5, 2/3, .73, .5])]:
        args = json.dumps(addr(title)) + ',12,"HEADLESS-1"'
        assert evaluate(f'return hl.plugin.tape.resize_column({json.dumps(addr(title))},{widths[0]},12,"HEADLESS-1").ok') == 'true'
        g = geometry(title, 12, monitor)
        pan_to(0 if title == 'first-center' else g['finish'] - g['width'], 12, monitor)
        focused, cursor = active(), ctl('-j', 'cursorpos')
        for direction, width in [(1, w) for w in widths] + [(-1, widths[-1])]:
            result = reply(f'omarchy_tape_bar.cycle_window({args},{direction})')
            assert result['ok'], result
            time.sleep(.08)
            g, client = geometry(title, 12, monitor), windows()[title]
            assert not client['floating'] and abs(g['fraction'] - width) < .00001, g
            assert active() == focused and ctl('-j', 'cursorpos') == cursor
            if direction == 1:
                assert abs(client['at'][0] + client['size'][0] / 2 - 720) <= 2, g
            else:
                edge = 0 if title == 'first-center' else g['finish'] - g['width']
                assert abs(g['offset'] - edge) < 1, g
        cases.append({'case': 'center_cycle_retains_width_on_exit', 'title': title, 'geometry': g})

def fullscreen_state(title):
    window = windows()[title]
    return {field: window[field] for field in ['fullscreen', 'fullscreenClient']}

def set_fullscreen(title, internal=2, client=2):
    focus(title)
    result = evaluate('return hl.dispatch(hl.dsp.window.fullscreen_state({window="address:'
                      + addr(title) + '",internal=' + str(internal) + ',client='
                      + str(client) + ',action="set"})).ok')
    assert result == 'true', result
    wait_for(lambda: fullscreen_state(title) == {'fullscreen': internal, 'fullscreenClient': client})

def rendered_camera(workspace=7):
    return reply('''(function() local r=hl.plugin.tape.snapshot(''' + str(workspace) + ''',"HEADLESS-1");
      return string.format('{"ok":%s,"offset":%f,"rendered":%f,"width":%f}',
        tostring(r.ok),r.offset or 0,r.renderedOffset or 0,r.width or 0) end)()''')

def smooth_action(method, event='{}'):
    result = reply('''(function() local r=_testTape.smooth_''' + method + '(' + event + ''');
      return string.format('{"ok":%s,"changed":%s}',tostring(r.ok),tostring(r.changed or false)) end)()''')
    assert result['ok'], (method, result)
    return result

def smooth_move(distance):
    return smooth_action('update', '{delta={x=' + str(-distance) + ',y=0}}')

def check_fullscreen_swipes():
    workspace, monitor = 7, 'HEADLESS-1'
    evaluate('hl.config({scrolling={column_width=0.5,fullscreen_on_one_column=false}})')
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="HEADLESS-1"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="7"}))')
    for suffix in 'abcde': launch('swipe' + suffix)
    title = 'swipeb'
    set_fullscreen(title)
    saved_fullscreen = fullscreen_state(title)
    original = rendered_camera()
    assert original['ok'], original
    assert evaluate('return hl.plugin.tape.snapshot().layoutFullscreen') == 'true'
    assert evaluate('return _testTape.snapshot() ~= nil') == 'true'

    # The fullscreen client must move during each update while keyboard focus
    # and both protocol/internal fullscreen states remain intact.
    before_x = windows()[title]['at'][0]
    focused = active()
    events = evaluate('return _focusEvents')
    (OUT / 'fullscreen-initial.json').write_text(json.dumps({'windows': {name: window
        for name, window in windows().items() if name.startswith('swipe')},
        'nativeCamera': original,
        'tapeGeometry': reply('''(function() local s=_testTape.snapshot();
          return string.format('{"columns":%d,"extent":%f,"offset":%f}',#s.columns,s.extent,s.offset) end)()'''),
        'luaWindows': evaluate('local rows={};for _,w in ipairs(hl.get_workspace_windows(hl.get_active_workspace())) do rows[#rows+1]=w.title..":"..tostring(w.hidden)..":"..tostring(w.fullscreen)..":"..tostring(w.layout and w.layout.column and w.layout.column.index) end;return table.concat(rows,"\\n")')}, indent=2))
    smooth_action('begin')
    samples = []
    for distance in [120, 80]:
        previous = rendered_camera()
        action = smooth_move(distance)
        current = rendered_camera()
        window = windows()[title]
        samples.append({'camera': current, 'windowX': window['at'][0], 'action': action,
          'afterGeometry': evaluate('local s=_testTape.snapshot();return s and tostring(s.offset)..":"..tostring(#s.columns)..":"..tostring(s.extent) or "nil"')})
        assert abs(current['offset'] - previous['offset'] - distance) < .6, samples
        assert abs(current['rendered'] - current['offset']) < .6, samples
        assert active() == focused and evaluate('return _focusEvents') == events
        assert fullscreen_state(title) == saved_fullscreen
    assert abs(windows()[title]['at'][0] - before_x + 200) <= 1, samples
    cases.append({'case': 'fullscreen_follows_fingers_without_focus_change',
                  'initial': original, 'initialWindowX': before_x, 'samples': samples,
                  'fullscreen': saved_fullscreen})

    smooth_action('end', '{cancelled=true}')
    restored = rendered_camera()
    assert abs(restored['offset'] - original['offset']) < .6, (original, restored)
    assert active() == focused and fullscreen_state(title) == saved_fullscreen
    assert windows()[title]['at'][0] == before_x
    cases.append({'case': 'fullscreen_cancel_restores_camera_and_focus', 'camera': restored})

    smooth_action('begin')
    smooth_move(original['width'])
    smooth_action('end', '{cancelled=false}')
    away = rendered_camera()
    assert active() != focused and fullscreen_state(title) == saved_fullscreen
    assert away['offset'] > original['offset'] + original['width'] / 2, away
    smooth_action('begin')
    smooth_move(original['offset'] - away['offset'])
    smooth_action('end', '{cancelled=false}')
    returned = rendered_camera()
    assert active() == focused and fullscreen_state(title) == saved_fullscreen
    assert abs(returned['offset'] - original['offset']) < 7, (original, returned)
    assert windows()[title]['at'][0] == 0 and windows()[title]['size'] == [1440, 900]
    cases.append({'case': 'fullscreen_swipe_away_and_return_preserves_client_mode',
                  'away': away, 'returned': returned, 'fullscreen': fullscreen_state(title)})

    # A second fullscreen column remains fullscreen while the other covers the
    # output. Navigation may not use only the workspace's covering FS window.
    set_fullscreen('swiped')
    assert fullscreen_state(title) == saved_fullscreen
    second_state = fullscreen_state('swiped')
    second_origin = rendered_camera()
    smooth_action('begin')
    smooth_move(-160)
    assert fullscreen_state(title) == saved_fullscreen
    assert fullscreen_state('swiped') == second_state
    assert abs(rendered_camera()['offset'] - second_origin['offset'] + 160) < .6
    smooth_action('end', '{cancelled=true}')
    cases.append({'case': 'multiple_fullscreen_columns_pan_without_exiting',
                  'first': fullscreen_state(title), 'second': second_state})

    # Regrab the rendered location during a native animated cancellation. The
    # test samples both sides of begin in one IPC request so elapsed animation
    # time cannot masquerade as a position jump caused by the gesture.
    focus(title)
    evaluate('hl.config({animations={enabled=true}});hl.animation({leaf="windowsMove",enabled=true,speed=10,bezier="default"})')
    resting = rendered_camera()
    smooth_action('begin')
    smooth_move(500)
    smooth_action('end', '{cancelled=true}')
    time.sleep(.06)
    regrab = reply('''(function()
      local before=hl.plugin.tape.snapshot(7,"HEADLESS-1")
      local r=_testTape.smooth_begin({})
      local after=hl.plugin.tape.snapshot(7,"HEADLESS-1")
      return string.format('{"ok":%s,"oldGoal":%f,"before":%f,"after":%f,"goal":%f}',
        tostring(r.ok),before.offset,before.renderedOffset,after.renderedOffset,after.offset)
      end)()''')
    assert regrab['ok'] and abs(regrab['oldGoal'] - regrab['before']) > 10, regrab
    assert abs(regrab['before'] - regrab['after']) < .6, regrab
    assert abs(regrab['goal'] - regrab['after']) < .6, regrab
    smooth_move(40)
    assert abs(rendered_camera()['offset'] - regrab['after'] - 40) < .6
    assert fullscreen_state(title) == saved_fullscreen
    assert fullscreen_state('swiped') == second_state
    smooth_action('end', '{cancelled=true}')
    assert abs(rendered_camera()['offset'] - resting['offset']) < .6
    wait_for(lambda: abs(rendered_camera()['rendered'] - resting['offset']) < 1)
    evaluate('hl.config({animations={enabled=false}})')
    cases.append({'case': 'fullscreen_regrab_tracks_rendered_position_and_cancel_goal',
                  'sample': regrab, 'restored': rendered_camera()})

    # Native edit guards intentionally retain their stronger fullscreen
    # restriction; camera support does not authorize destructive layout edits.
    context = ',7,"HEADLESS-1")'
    for name, expression in [
        ('resize', 'hl.plugin.tape.resize_column(' + json.dumps(addr('swipec')) + ',0.667' + context),
        ('reorder', 'hl.plugin.tape.reorder(' + json.dumps(addr('swipec')) + ','
         + json.dumps(addr('swipee')) + ',"after"' + context)]:
        before = rendered_camera()
        assert evaluate('return ' + expression + '.ok') == 'false', name
        assert rendered_camera() == before
        cases.append({'case': 'fullscreen_camera_keeps_' + name + '_guard'})

    # A floating fullscreen client uses Hyprland's default fullscreen handler.
    # Addressing bypasses currentTape's ordinary floating-focus exclusion, so
    # these checks specifically exercise the fullscreen handler safety guard.
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="8"}))')
    launch('unsafe-tile')
    launch('unsafe-fullscreen')
    evaluate('return hl.dispatch(hl.dsp.window.float({action="set"}))')
    set_fullscreen('unsafe-fullscreen')
    unsafe_state = fullscreen_state('unsafe-fullscreen')
    before = windows()
    for operation in ['snapshot(8,"HEADLESS-1")', 'pan(100,false,8,"HEADLESS-1")',
                      'pan_direct(100,false,8,"HEADLESS-1")']:
        assert evaluate('return hl.plugin.tape.' + operation + '.ok') == 'false', operation
    assert evaluate('return _testTape.snapshot() == nil') == 'true'
    smooth_action('begin')
    smooth_move(150)
    smooth_action('end', '{cancelled=true}')
    assert fullscreen_state('unsafe-fullscreen') == unsafe_state
    for name in ['unsafe-tile', 'unsafe-fullscreen']:
        assert windows()[name]['at'] == before[name]['at']
        assert windows()[name]['size'] == before[name]['size']
    cases.append({'case': 'default_fullscreen_handler_camera_rejected_without_mutation'})

def check_window_collections():
    first_case = len(cases)
    assert ARGS.cycle_bindings, 'Window collection checks require --cycle-bindings'
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="HEADLESS-1"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="9"}))')
    for title in ['cycle-a', 'cycle-b', 'cycle-c']:
        launch(title)

    def snapshot(): return reply('omarchy_tape_bar.snapshot("HEADLESS-1")')
    def column(title):
        address = addr(title)
        return next(c for c in snapshot()['columns'] if any(m['address'] == address for m in c['members']))
    def cycle(title, direction=1, via_bar=False):
        if via_bar:
            result = reply('omarchy_tape_bar.cycle_window(' + json.dumps(addr(title)) + ',9,"HEADLESS-1",' + str(direction) + ')')
            assert result['ok'], result
        else:
            focus(title)
            assert evaluate('return omarchy_cycle_window_width(hl.get_active_window(),' + str(direction) + ').ok') == 'true'
    def cycle_state(title):
        return evaluate('local w;for _,c in ipairs(hl.get_windows()) do if c.address==' + json.dumps(addr(title)) + ''' then w=c end end;
            local s=omarchy_window_width_cycle_state(w);return tostring(w.stable_id)..":"..tostring(w.floating)..":"..tostring(s and s.stage)..":"..tostring(w.hidden)''')

    initial = column('cycle-b')
    if ARGS.baseline_bar:
        evaluate('_baselineBar=dofile(' + json.dumps(str(ARGS.baseline_bar.resolve())) + ').new(hl,_testTape,function(r) return r end)')
        reply('_baselineBar.snapshot("HEADLESS-1")')
    cycle('cycle-b')
    before = cycle_state('cycle-b')
    floating = column('cycle-b')
    assert floating['floating'] and floating['columnId'] == initial['columnId']
    if ARGS.baseline_bar:
        assert addr('cycle-b') in [c['address'] for c in reply('_baselineBar.snapshot("HEADLESS-1")')['columns']]
    launch('cycle-d')
    after_launch = column('cycle-b')
    after = cycle_state('cycle-b')
    assert after_launch['columnId'] == initial['columnId'] and after_launch['index'] == initial['index']
    assert after_launch['floating'] and not after_launch['focused']
    if ARGS.baseline_bar:
        assert addr('cycle-b') in [c['address'] for c in reply('_baselineBar.snapshot("HEADLESS-1")')['columns']]
    cases.append({'case': 'super_o_float_survives_new_client', 'cycleStateBefore': before, 'cycleStateAfter': after})

    # Re-executing the actual cycle section reproduces config reload's lost
    # local state without resetting the bar's own history. Visibility must no
    # longer depend on this optional keyboard integration state.
    evaluate('dofile(' + json.dumps(str(OUT / 'window-width-cycle.lua')) + ')')
    assert ':nil:' in cycle_state('cycle-b')
    lost_state = column('cycle-b')
    assert lost_state['floating'] and lost_state['columnId'] == initial['columnId']
    assert lost_state['index'] == initial['index']
    baseline_missing = None
    if ARGS.baseline_bar:
        baseline = reply('_baselineBar.snapshot("HEADLESS-1")')
        baseline_missing = addr('cycle-b') not in [c['address'] for c in baseline['columns']]
        assert baseline_missing, baseline
    cases.append({'case': 'float_survives_lost_cycle_state', 'previousBackendLostTile': baseline_missing})
    ctl('reload')
    assert not ctl('configerrors'), ctl('configerrors')
    assert column('cycle-b')['floating']
    launch('cycle-e')
    assert column('cycle-b')['floating']
    cases.append({'case': 'float_survives_full_reload_and_new_client'})

    focused = active()
    original_size = windows()['cycle-b']['size']
    for direction in (1, -1):
        cycle('cycle-b', direction, via_bar=True)
        assert active() == focused
        assert windows()['cycle-b']['floating'] and windows()['cycle-b']['size'] == original_size
    cases.append({'case': 'strip_centers_reloaded_float_without_focus_or_size_change'})

    # Start fresh for real native stack semantics and top-to-bottom membership.
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="10"}))')
    for title in ['stack-a', 'stack-b', 'stack-c']:
        launch(title)
    focus('stack-b')
    assert evaluate('return hl.dispatch(hl.dsp.layout("consume_or_expel prev")).ok') == 'true'
    stack = column('stack-a')
    assert stack['memberCount'] == 2
    assert [m['title'] for m in stack['members']] == ['stack-a', 'stack-b']
    assert [m['indexInColumn'] for m in stack['members']] == [0, 1]
    assert windows()['stack-a']['at'][1] < windows()['stack-b']['at'][1]
    fields = evaluate('local w=hl.get_active_window();local r={};for k,v in pairs(w.layout) do r[#r+1]=k..":"..tostring(v) end;for k,v in pairs(w.layout.column) do r[#r+1]="column."..k..":"..tostring(v) end;return table.concat(r,"\\n")')
    cases.append({'case': 'stack_members_follow_real_vertical_order', 'titles': [m['title'] for m in stack['members']], 'nativeLayoutFields': fields})
    stack_id = stack['columnId']
    focus('stack-a')
    assert column('stack-a')['columnId'] == stack_id and column('stack-a')['address'] == addr('stack-a')
    focus('stack-c')
    assert column('stack-a')['address'] == addr('stack-a')
    result = reply('omarchy_tape_bar.focus(' + json.dumps(addr('stack-b')) + ',10,"HEADLESS-1")')
    assert result['ok'] and active() == addr('stack-b'), result
    assert column('stack-a')['columnId'] == stack_id and column('stack-a')['address'] == addr('stack-b')
    cases.append({'case': 'stack_identity_and_last_used_icon_survive_focus_changes'})

    source, target = addr('stack-b'), addr('stack-c')
    result = reply('omarchy_tape_bar.reorder(' + json.dumps(source) + ',' + json.dumps(target) + ',"after",10,"HEADLESS-1")')
    assert result['ok'] and result['changed'], result
    moved = column('stack-a')
    assert moved['columnId'] == stack_id and moved['memberCount'] == 2
    assert [m['title'] for m in moved['members']] == ['stack-a', 'stack-b']
    assert moved['index'] == column('stack-c')['index'] + 1
    cases.append({'case': 'drag_reorders_whole_native_stack'})

    focus('stack-b')
    assert evaluate('return omarchy_cycle_window_width(hl.get_active_window(),1).ok') == 'true'
    assert column('stack-b')['floating'] and column('stack-b')['memberCount'] == 1
    assert column('stack-a')['memberCount'] == 1 and column('stack-a')['columnId'] == stack_id
    launch('stack-d')
    assert column('stack-b')['floating']
    focus('stack-b')
    for _ in range(2):
        assert evaluate('return omarchy_cycle_window_width(hl.get_active_window(),1).ok') == 'true'
    restored = column('stack-a')
    assert restored['memberCount'] == 2 and restored['columnId'] == stack_id
    assert [m['title'] for m in restored['members']] == ['stack-a', 'stack-b']
    cases.append({'case': 'stack_member_float_launch_and_restore'})

    # Exercise the same arrangement on a real portrait headless output.
    evaluate('hl.monitor({output="HEADLESS-2",mode="900x1440@60",position="1440x0",scale=1})')
    wait_for(lambda: any(m['name'] == 'HEADLESS-2' and m['width'] == 900 and m['height'] == 1440 for m in json.loads(ctl('-j','monitors'))))
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="HEADLESS-2"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="11"}))')
    for title in ['portrait-a', 'portrait-b']:
        launch(title)
    focus('portrait-b')
    assert evaluate('return hl.dispatch(hl.dsp.layout("consume_or_expel prev")).ok') == 'true'
    portrait = reply('omarchy_tape_bar.snapshot("HEADLESS-2")')['columns']
    assert len(portrait) == 1 and portrait[0]['memberCount'] == 2
    assert [m['title'] for m in portrait[0]['members']] == ['portrait-a', 'portrait-b']
    assert windows()['portrait-a']['at'][1] < windows()['portrait-b']['at'][1]
    cases.append({'case': 'portrait_stack_members_follow_vertical_order'})
    (OUT / 'collections-snapshots.json').write_text(json.dumps({'afterLaunch': after_launch,
        'lostCycleState': lost_state, 'restoredStack': restored, 'portraitStack': portrait}, indent=2) + '\n')
    print(str(len(cases) - first_case) + ' private window-collection lifecycle cases passed')

try:
    with (OUT/'compositor.log').open('w') as log:
        compositor=subprocess.Popen(['Hyprland','--config',str(config)],env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
    for _ in range(100):
        if compositor.poll() is not None: raise RuntimeError('private compositor failed; see '+str(OUT/'compositor.log'))
        sockets=list((runtime/'hypr').glob('*/.socket.sock'))
        if sockets:
            env['HYPRLAND_INSTANCE_SIGNATURE']=sockets[0].parent.name
            displays=[p.name for p in runtime.glob('wayland-*') if not p.name.endswith('.lock')]
            if displays: env['WAYLAND_DISPLAY']=displays[0];break
        time.sleep(.1)
    else: raise RuntimeError('private compositor startup timeout')
    for monitor in ['HEADLESS-1','HEADLESS-2']: ctl('output','create','headless',monitor)
    assert not ctl('configerrors'),ctl('configerrors')
    # Wait for modes to become usable; allocator failures can leave a mapped
    # headless output at 0x0 without making compositor startup fail.
    wait_for(lambda: len(json.loads(ctl('-j','monitors'))) == 2 and all(m['width'] == 1440 and m['height'] == 900 for m in json.loads(ctl('-j','monitors'))))
    monitors=json.loads(ctl('-j','monitors','all'))
    assert all(m['name'].startswith(('HEADLESS-','WAYLAND-')) for m in monitors),monitors
    active_monitors=json.loads(ctl('-j','monitors'))
    assert len(active_monitors)==2 and all(m['name'].startswith('HEADLESS-') for m in active_monitors),active_monitors
    (OUT/'monitors.json').write_text(json.dumps(monitors,indent=2))
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="HEADLESS-1"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="1"}))')
    if ARGS.collections_only:
        check_window_collections()
        assert not ctl('configerrors'), ctl('configerrors')
        (OUT / 'results.json').write_text(json.dumps(cases, indent=2) + '\n')
        raise SystemExit(0)
    for title in 'ABCDEFG': launch(title)
    evaluate('return hl.dispatch(hl.dsp.focus({monitor="HEADLESS-2"}))')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="2"}))')
    for title in 'XYZ': launch(title)
    state=reply('omarchy_tape_bar.snapshot_all({"HEADLESS-1","HEADLESS-2"})')
    assert state['protocolVersion']==2 and len(state['snapshots'])==2,state
    assert all(s['nativeProtocolVersion']==2 and s['capabilities']['addressedCamera'] for s in state['snapshots'])
    cases.append({'case':'protocol_v2_bulk_snapshot','monitors':2})
    focused=active(); events=evaluate('return _focusEvents')
    width=camera()['width'];pan_to(width/2)
    assert active()==focused and evaluate('return _focusEvents')==events
    cases.append({'case':'addressed_pan_nonfocused_monitor','offset':camera()['offset']})
    # Use an interior visible anchor: becoming the first/last native column
    # changes Hyprland's boundary gap by 3px even with an identical camera.
    close_preserving('A','C')
    close_preserving('G','C')
    focus('F')
    evaluate('return hl.dispatch(hl.dsp.window.float({action="set"}))')
    width=camera()['width'];pan_to(width/2)
    assert active()==addr('F')
    cases.append({'case':'addressed_camera_floating_focus','offset':camera()['offset']})
    close_preserving('B','D')
    # Addressed reorder and token invalidation use the loaded native bridge.
    focused=active();anchor_x=windows()['C']['at'][0]
    evaluate('for _,w in ipairs(hl.get_windows()) do if w.address=='+json.dumps(addr('C'))+' then _pending=_testTape.prepare_close(w) end end; return _pending ~= nil')
    source,target=addr('D'),addr('E')
    result=reply('omarchy_tape_bar.reorder('+json.dumps(source)+','+json.dumps(target)+',"after",1,"HEADLESS-1")')
    assert result['ok'] and result['changed'],result
    time.sleep(.04)
    order=[c['address'] for c in reply('omarchy_tape_bar.snapshot("HEADLESS-1")')['columns']]
    assert order.index(source)==order.index(target)+1 and active()==focused
    assert abs(windows()['C']['at'][0]-anchor_x)<=2
    cases.append({'case':'addressed_reorder_floating_focus'})
    old_camera=camera()
    assert evaluate('return _testTape.finish_close(_pending).changed')=='false'
    assert camera()==old_camera
    cases.append({'case':'reorder_invalidates_pending_close'})
    # Stale context must not mutate any live camera or focus.
    before=camera();focused=active()
    rejected=evaluate('return hl.plugin.tape.pan(100,false,1,"HEADLESS-2").ok')
    assert rejected=='false' and camera()==before and active()==focused
    cases.append({'case':'reject_stale_camera_context'})
    # Old lifecycle owners cannot clear their successor's region.
    region='{{monitor="HEADLESS-1",x=0,y=0,width=100,height=26}}'
    assert reply('omarchy_tape_bar.protect_regions('+region+',"old")')['ok']
    assert reply('omarchy_tape_bar.protect_regions('+region+',"new")')['ok']
    assert float(evaluate('return hl.plugin.tape.info().protectedRegionCount'))==2
    assert reply('omarchy_tape_bar.protect_regions({{monitor="HEADLESS-1",x=0,y=0,width=0,height=0}},"old")')['ok']
    assert float(evaluate('return hl.plugin.tape.info().protectedRegionCount'))==1
    cases.append({'case':'retiring_owner_cannot_clear_successor'})
    check_minimal_clicks('half',3,.5)
    evaluate('hl.config({scrolling={column_width=0.667,fullscreen_on_one_column=true}})')
    check_minimal_clicks('twothirds',4,.667)
    # A column with an explicit full-width choice remains full width.
    focus('twothirdsc')
    assert evaluate('return _testTape.resize(1).ok')=='true'
    full=geometry('twothirdsc',4,'HEADLESS-1')
    assert abs(full['fraction']-1)<.00001,full
    pan_to(full['start']-full['width']/4,4,'HEADLESS-1')
    click_fitting('twothirdsc',full['start'],'explicit_full_width_click',4,'HEADLESS-1')
    # Test native fallback with focus on another output and on a floating
    # window. Capture the target camera before focusing it. Floating tests
    # use Tape.jump directly: the existing bootstrap cursor-refocus policy
    # can reactivate a floater overlapping the selected tile's center, which
    # is separate from the camera-fitting behavior covered here.
    for scenario in ['cross_monitor','floating_focus']:
        if scenario=='floating_focus':
            launch('floater')
            evaluate('return hl.dispatch(hl.dsp.window.float({action="set"}))')
        for partial in [False,True]:
            if scenario=='cross_monitor': focus('Z')
            else: focus('floater')
            target=geometry('twothirdsb',4,'HEADLESS-1')
            initial=(target['finish']-target['width']-target['width']/4 if partial else
                     target['start']-(target['width']-(target['finish']-target['start']))/2)
            pan_to(initial,4,'HEADLESS-1')
            expected=target['finish']-target['width'] if partial else initial
            click_fitting('twothirdsb',expected,scenario+('_right_partial' if partial else '_already_visible'),4,'HEADLESS-1',raw_jump=scenario=='floating_focus')
    evaluate('return hl.dispatch(hl.dsp.focus({workspace="5"}))')
    launch('singleton')
    single=geometry('singleton',5,'HEADLESS-1')
    assert abs(single['fraction']-.667)<.00001,single
    assert abs(single['finish']-single['start']-single['width'])<.6,single
    cases.append({'case':'singleton_still_full_width','geometry':single,
                  'windowWidth':windows()['singleton']['size'][0]})
    check_single_center(single["width"])
    check_background_widths()
    check_focused_widths()
    check_bar_browse_pointer()
    check_center_cycle()
    check_fullscreen_swipes()
    if ARGS.cycle_bindings:
        check_window_collections()
    assert not ctl('configerrors'),ctl('configerrors')
    (OUT/'results.json').write_text(json.dumps(cases,indent=2)+'\n')
    print(f'{len(cases)} private two-output compositor cases passed')
finally:
    (OUT/'partial-results.json').write_text(json.dumps(cases,indent=2)+'\n')
    for client in clients:
        if client.poll() is None:client.terminate()
        try:client.wait(timeout=2)
        except subprocess.TimeoutExpired:client.kill();client.wait()
    if compositor is not None and compositor.poll() is None:
        compositor.terminate()
        try:compositor.wait(timeout=5)
        except subprocess.TimeoutExpired:compositor.kill();compositor.wait()
    for log in (runtime/'hypr').glob('*/hyprland.log'):
        shutil.copy2(log,OUT/'hyprland.log')
    shutil.rmtree(runtime)

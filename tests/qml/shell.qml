import QtQuick
import QtTest 1.2
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "LayoutStrip" as LayoutStrip

ShellRoot {
  id: harness
  property int checks: 0
  property int failures: 0
  property int stage: 0
  property real heldOffset: 0
  property var rightArrow: null
  property var leftArrow: null
  property var writes: []
  property int hostPresses: 0
  property bool hostPlaced: true
  property int priorRounding: 0
  property real priorCenter: 0
  property real priorWidth: 0
  property var priorTile: null
  property point pressPosition: Qt.point(0,0)
  property var requestedCommands: []
  property var movedWidget: null
  readonly property bool capturePopup: Quickshell.env("STRIP_TEST_POPUP")==="1"
  readonly property bool pooledHost: Quickshell.env("STRIP_TEST_HOST")==="pooled"
  readonly property var widget: loader.item

  function check(condition, name) {
    checks++;
    if (!condition) { failures++; console.error("FAIL", name, widget ? widget.debugState() : "no widget"); }
    else console.log("PASS", name);
  }
  function closeEnough(a,b) { return Math.abs(a-b) < 0.6; }
  function descendants(item, result) {
    if (!item) return result;
    result.push(item);
    if (item.children) for (var i=0; i<item.children.length; i++) descendants(item.children[i], result);
    return result;
  }
  function named(name) {
    var all=descendants(widget, []);
    for(var i=0;i<all.length;i++) if(all[i].objectName===name) return all[i];
    return null;
  }
  function snapshot(count, focus, workspace) {
    var columns=[];
    for(var i=0;i<count;i++) columns.push({address:"0x"+(i+1).toString(16),class:["chatgpt","google-chrome","md.obsidian.Obsidian"][i%3],title:"Test app "+(i+1),size:["small","medium","large"][i%3],focused:i===focus});
    return {reorderAvailable:true,workspaceId:workspace||1,activeAddress:focus>=0?columns[focus].address:"",columns:columns};
  }
  // Read actual rendered positions, including Row inset and viewport scrolling.
  function tileLeft(address) {
    return tileFor(address).mapToItem(widget.viewportItem,0,0).x;
  }
  function middleAtPointer(address) {
    var count=requestedCommands.length;
    events.mouseClick(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.MiddleButton,Qt.NoModifier,1);
    var command=requestedCommands[count];
    check(requestedCommands.length===count+1 && command[1]==="close" && command[2]===address,
      "Stationary middle click issues exactly one close for "+address);
  }
  function stackSnapshot(representative, count, withFloat) {
    var result = snapshot(3, 0, 13);
    var members = [];
    for (var i = 0; i < (count || 3); i++) members.push({address: "0x" + (10 + i).toString(16),
      class: ["google-chrome", "chatgpt", "md.obsidian.Obsidian"][i % 3],
      title: ["Top · Browser", "Middle · Chat", "Bottom · Notes"][i % 3], focused: i === representative,
      floating: false, indexInColumn: i});
    result.columns[0] = {columnId: "stack-a", address: members[representative].address,
      class: members[representative].class, title: members[representative].title, size: "small",
      focused: true, members: members, memberCount: members.length, floating: false};
    result.columns[1].columnId = "stack-b";
    result.columns[1].size = "small";
    result.columns[2].columnId = "float-c";
    result.columns[2].floating = withFloat !== false;
    result.columns[2].size = "small";
    result.activeAddress = members[representative].address;
    result.reorderAvailable = true;
    return result;
  }
  function childNamed(item, name) { return descendants(item, []).filter(function(child) { return child.objectName === name; })[0]; }
  function badgeTarget(tile) { return fakeBar.clickTargets.filter(function(target) { return target.objectName === "layoutStackTarget" && target.tileItem === tile; })[0]; }
  function capture(item, name) {
    var directory = Quickshell.env("STRIP_TEST_ARTIFACTS");
    if (!directory) return;
    test.stop();
    item.grabToImage(function(result) {
      check(result.saveToFile(directory + "/" + name + ".png"), name + " screenshot saved");
      item.grabToImage(function(large) {
        check(large.saveToFile(directory + "/" + name + "-2x.png"), name + " 2x screenshot saved");
        test.start();
      }, Qt.size(Math.round(item.width * 2), Math.round(item.height * 2)));
    });
  }
  function move(item,x,y) { check(events.mouseMove(item,x,y,1,Qt.NoButton,Qt.NoModifier),"QTest mouse move delivered"); }
  function away() { move(canvas,2,2); }
  Connections { target: widget; function onActionRequested(command) { harness.requestedCommands.push(command); } }
  function tileFor(address) { return allTiles().filter(function(tile) { return tile.modelData.address === address; })[0]; }
  function allTiles() { return descendants(widget,[]).filter(function(item){return item.objectName==="layoutTile";}); }
  function surfaces() { return descendants(widget,[]).filter(function(item){return item.objectName==="tileSurface";}); }
  function underlines() { return descendants(widget,[]).filter(function(item){return item.objectName==="widthUnderline";}); }
  function popup() { return widget.menuPanel; }
  function options() { return descendants(popup().contentItem[0],[]).filter(function(item){return item.objectName==="menuOption";}); }
  function optionHit(option) { return option.children.filter(function(item){return "borderSpec" in item && item.height===Style.space(32);})[0]; }
  function preview(name, after) {
    if(!capturePopup) { if(after) after(); return; }
    test.stop();
    canvas.grabToImage(function(result){
      check(result.saveToFile(Qt.resolvedUrl(name).toString().replace("file://","")),name+" saved");
      if(after) after();
      test.start();
    });
  }
  function finish() {
    Style.cornerRadius=priorRounding;
    console.log("STRIP_INPUT_RESULTS",JSON.stringify({host:pooledHost?"pooled":"legacy",checks:checks,failures:failures}));
    test.stop();
    Qt.quit();
  }

  QtObject {
    id: fakeShell
    property var appLibrary: fixtureIcons
    function updateEntryInline(name,entry) { harness.writes.push({name:name,entry:entry}); }
  }
  QtObject {
    id: fixtureIcons
    function iconSource(name) {
      // The real host supplies an app icon index; QPA offscreen has no desktop
      // theme integration. Use the runner's discovered read-only app assets.
      var key = String(name).toLowerCase();
      var path = key.indexOf("chrome") >= 0 ? Quickshell.env("STRIP_TEST_BROWSER_ICON")
        : key.indexOf("obsidian") >= 0 ? Quickshell.env("STRIP_TEST_NOTES_ICON") : "";
      return path ? "file://" + path : Quickshell.iconPath(name, true);
    }
  }
  QtObject {
    id: fakeBar
    property string position: "bottom"
    property bool vertical: false
    property int barSize: 26
    property color barForeground: Commons.Color.foreground
    property string fontFamily: Style.font.family
    property var shell: fakeShell
    property var moduleSlots: [leftSlot, centerSlot, hostSlot]
    property string centerAnchor: "clock"
    function layoutEntries(region) {
      return region === "left" ? [{id:"left"},{id:"user1.layout-strip"}] : region === "center" ? [{id:"clock"}] : [];
    }
    function entryId(entry) { return typeof entry === "string" ? entry : entry.id; }
    function dropBarModule(slot, region, before) { harness.movedWidget={region:region,before:before,slot:slot}; }
    property var activePopout: null
    property var clickTargets: []
    function registerClickTarget(item) { if(clickTargets.indexOf(item)<0) clickTargets=clickTargets.concat([item]); }
    function unregisterClickTarget(item) { clickTargets=clickTargets.filter(function(target){return target!==item;}); }
    function targetBelongsToWindow(item, window) { return true; }
    function showTooltip(item, text) {}
    function hideTooltip(item) {}
    function moduleTargetClickable(target) {
      return target && target.visible !== false && target.opacity !== 0 &&
        target.interactive !== false && target.pressable !== false &&
        target.concealed !== true && typeof target.triggerPress === "function";
    }
    function moduleClickTargetAt(slot, x, y) {
      for (var i=clickTargets.length-1; i>=0; i--) {
        var target=clickTargets[i];
        if (moduleTargetClickable(target) && Util.itemContainsPoint(target,slot,x,y)) return target;
      }
      return moduleTargetClickable(slot.activeItem) ? slot.activeItem : null;
    }
    function pressModuleClickTarget(slot, button, x, y) {
      var target=moduleClickTargetAt(slot,x,y);
      if (!target) return false;
      target.triggerPress(button);
      return true;
    }
    function requestPopout(item) {
      if(activePopout===item) return;
      if(activePopout) {
        if("closeForPopoutSwitch" in activePopout) activePopout.closeForPopoutSwitch();
        else if("close" in activePopout) activePopout.close();
      }
      activePopout=item;
    }
    function releasePopout(item) { activePopout=null; }
  }
  PanelWindow {
    id: panel
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "layout-strip-input-tests"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors { bottom: true; left: true }
    implicitWidth: 496
    implicitHeight: 60
    color: Commons.Color.bar.background
    Item {
      id: canvas
      anchors.fill: parent
      Rectangle { anchors.fill:parent; color:Commons.Color.bar.background; z:-100 }
      Item { id:leftSlot; x:8; width:10; height:26; property string moduleName:"left"; property string region:"left"; property var activeItem:leftSlot }
      Item { id:centerSlot; x:panel.width/2-10; width:20; height:26; property string moduleName:"clock"; property string region:"center"; property var activeItem:centerSlot }
      Item { id:parkingPool; visible:false; width:220; height:26 }
      Item {
        id: hostSlot
        x:18; y:15
        property string moduleName: "user1.layout-strip"
        property string region: "left"
        property var entry: ({id:moduleName})
        property var activeItem: loader.item
        readonly property Item widgetRoom: widgetArea
        readonly property Item widgetHolder: holder
        width:widget ? widget.implicitWidth : 0
        height:26
        Rectangle { anchors.fill: parent; z: -100; color: Commons.Color.bar.background }
        Loader {
          id: loader
          parent: harness.pooledHost ? widgetHost : (harness.hostPlaced ? hostSlot : parkingPool)
          anchors.fill: parent
          sourceComponent: LayoutStrip.BarWidget { backendEnabled:false }
          onLoaded: { item.bar=fakeBar; item.measureGap(); item.applySnapshot(harness.snapshot(12,0,1)); }
        }
        // The current host lends its stable WidgetHost to a slot's holder;
        // older bars put the Loader directly in the slot. Keep the overlay a
        // slot sibling in both cases, matching the real pointer stacking.
        Item {
          id: widgetArea
          anchors.fill: parent
          visible: harness.pooledHost
          Item {
            id: holder
            anchors.fill: parent
            Item {
              id: widgetHost
              parent: harness.hostPlaced ? holder : parkingPool
              anchors.fill: parent
            }
          }
        }
        MouseArea {
          id: modulePointer
          anchors.fill:parent
          acceptedButtons:Qt.LeftButton
          propagateComposedEvents:true
          property bool dragging:false
          property bool suppressClick:false
          property var heldTarget:null
          property real pressedX:0
          property real pressedY:0
          function hold(target,button) {
            if(heldTarget && heldTarget!==target && "heldButtons" in heldTarget) heldTarget.heldButtons=Qt.NoButton;
            heldTarget=target && "heldButtons" in target ? target : null;
            if(heldTarget) heldTarget.heldButtons=button;
          }
          onPressed:function(mouse) {
            harness.hostPresses++;
            dragging=false;
            suppressClick=false;
            pressedX=mouse.x;
            pressedY=mouse.y;
            hold(fakeBar.moduleClickTargetAt(hostSlot,mouse.x,mouse.y),mouse.button);
          }
          onPositionChanged:function(mouse) {
            if(!(mouse.buttons & Qt.LeftButton)) return;
            if(Math.abs(mouse.x-pressedX)+Math.abs(mouse.y-pressedY)>=Style.space(4)) {
              dragging=true;
              hold(null);
            }
          }
          onReleased:function(mouse) {
            hold(null);
            suppressClick=dragging;
            dragging=false;
            mouse.accepted=suppressClick;
          }
          onCanceled:{ dragging=false; suppressClick=false; hold(null); }
          onClicked:function(mouse) {
            if(suppressClick) { suppressClick=false; mouse.accepted=true; return; }
            if(!fakeBar.pressModuleClickTarget(hostSlot,mouse.button,mouse.x,mouse.y)) mouse.accepted=false;
          }
        }
      }
      TestEvent { id: events }
    }
  }

  Timer {
    id: test
    interval: 220
    running: true
    repeat: true
    onTriggered: {
      try {
        switch(harness.stage++) {
        case 0:
          widget.measureGap();
          priorRounding=Style.cornerRadius;
          harness.rightArrow=harness.named("rightArrow");
          harness.leftArrow=harness.named("leftArrow");
          check(!!rightArrow && !!leftArrow,"Arrow objects found");
          check(widget.backendEnabled===false,"Real navigation disabled");
          var inputRegion=widget.protectedRegion();
          var stripPoint=named("layoutStrip").mapToItem(panel.contentItem,0,0);
          check(inputRegion.length===4 && inputRegion.every(function(value){return isFinite(value);}) &&
            closeEnough(inputRegion[0],widget.Screen.virtualX+stripPoint.x) &&
            closeEnough(inputRegion[1],widget.Screen.virtualY+panel.screen.height-panel.height+stripPoint.y),
            "Protected input region uses exact global coordinates for the bottom bar");
          check(closeEnough(inputRegion[2],widget.stripWidth) && closeEnough(inputRegion[3],widget.barSize),
            "Native protection is scoped to the strip rectangle");
          check(closeEnough(widget.geometryGap,panel.width/2-centerSlot.width/2-leftSlot.width-Style.space(8)),"Measured left-to-clock gap");
          check(closeEnough(widget.capacity,widget.geometryGap*0.85),"Capacity is 85% of available gap");
          check(widget.overflow && closeEnough(widget.stripWidth,widget.capacity),"Overflow fills permitted width");
          check(closeEnough(rightArrow.parent.x,(widget.width-widget.stripWidth)/2),"Strip is centered inside the available gap");
          check(closeEnough(widget.viewportWidth,widget.capacity-widget.endSpace*2),"Arrow space reserved outside viewport");
          var tiles=descendants(widget,[]).filter(function(item){return item.objectName==="layoutTile";});
          check(tiles.length===12 && tiles.every(function(tile){
            var icons=tile.children.filter(function(child){return "sourceSize" in child;});
            return icons.length===1 && icons[0].width===widget.iconSize && icons[0].height===widget.iconSize;
          }),"Every app icon has an identical square canvas");
          check(tiles.every(function(tile){
            var lines=tile.children.filter(function(child){return closeEnough(child.height,Style.space(2)) && child.opacity===0.9;});
            var factor=tile.modelData.size==="large"?2:tile.modelData.size==="medium"?1.5:1;
            return lines.length===1 && closeEnough(lines[0].width,widget.iconSize*factor) && closeEnough(lines[0].x,(tile.width-lines[0].width)/2);
          }),"Underlines are centered at exact 1:1.5:2 widths");
          check(fakeBar.clickTargets.indexOf(rightArrow)>=0 && fakeBar.clickTargets.indexOf(leftArrow)>=0,"Arrows register after delayed bar injection");
          check((pooledHost ? widgetArea.z : loader.z)>modulePointer.z,"Widget rises above bar host pointer area");
          check(closeEnough(widget.scrollOffset,0),"First focused column initially visible");
          widget.setOffset(-500,false);
          check(closeEnough(widget.scrollOffset,0),"Negative scrolling clamps to start");
          widget.setOffset(99999,false);
          check(closeEnough(widget.scrollOffset,widget.maximumOffset),"Scrolling clamps to end");
          widget.setOffset(0,false);
          check(widget.arrowMode==="hover","Hover is default scroll mode");
          away();
          move(rightArrow,rightArrow.width/2,rightArrow.height/2);
          break;
        case 1:
          check(widget.scrollDirection===1 && widget.scrollOffset>10,"Real pointer hover starts smooth right scroll");
          heldOffset=widget.scrollOffset;
          away();
          break;
        case 2:
          check(widget.scrollDirection===0 && closeEnough(widget.scrollOffset,heldOffset),"Hover exit stops scrolling");
          widget.chooseMode("click");
          check(widget.arrowMode==="click" && writes.length===1,"Click mode is exclusive and persisted through host API");
          check(writes[0].name==="user1.layout-strip" && writes[0].entry.arrowMode==="click","Click persistence passes correct id and mode");
          move(rightArrow,rightArrow.width/2,rightArrow.height/2);
          heldOffset=widget.scrollOffset;
          break;
        case 3:
          check(closeEnough(widget.scrollOffset,heldOffset),"Click mode does not scroll on hover");
          check(events.mousePress(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.LeftButton,Qt.NoModifier,1),"QTest click hold press delivered");
          break;
        case 4:
          check(widget.scrollDirection===1 && widget.scrollOffset>heldOffset+1,"Holding click scrolls continuously after the tap threshold");
          check(events.mouseRelease(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.LeftButton,Qt.NoModifier,1),"QTest click hold release delivered");
          heldOffset=widget.scrollOffset;
          break;
        case 5:
          check(widget.scrollDirection===0 && closeEnough(widget.scrollOffset,heldOffset),"Releasing click immediately stops scroll");
          check(hostPresses===0,"Host drag MouseArea did not steal pointer input");
          widget.setOffset(100,false);
          check(events.mouseWheel(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.NoButton,Qt.NoModifier,0,120,1),"QTest vertical wheel event delivered over an arrow");
          break;
        case 6:
          check(closeEnough(widget.scrollOffset,100-widget.iconSize*3),"Wheel up scrolls left through real MouseArea event");
          check(events.mouseWheel(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.NoButton,Qt.NoModifier,0,-120,1),"QTest wheel down delivered over an arrow");
          break;
        case 7:
          check(closeEnough(widget.scrollOffset,100),"Wheel down scrolls right");
          check(events.mouseWheel(widget,widget.width/2,widget.height/2,Qt.NoButton,Qt.NoModifier,-120,0,1),"QTest horizontal wheel event delivered");
          break;
        case 8:
          check(closeEnough(widget.scrollOffset,100+widget.iconSize*3),"Horizontal scrolling preserved");
          check(events.mousePress(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.RightButton,Qt.NoModifier,1),"QTest right press delivered");
          check(widget.menuOpen && widget.scrollDirection===0,"Right-click opens arrow mode popup and pauses scrolling");
          check(fakeBar.activePopout!==widget && fakeBar.activePopout===harness.popup().coordinatorKey,"Context menu coordinates without selecting the widget's panel underline");
          // Close before mapping the focus-taking popup: validate its event
          // path without changing the user's active window or desktop focus.
          widget.chooseMode("hover");
          events.mouseRelease(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.RightButton,Qt.NoModifier,1);
          check(widget.arrowMode==="hover" && !widget.menuOpen && writes.length===2,"Popup selection restores exclusive hover mode");
          check(writes[1].name==="user1.layout-strip" && writes[1].entry.arrowMode==="hover","Hover persistence passes correct id and mode");
          away();
          move(rightArrow,rightArrow.width/2,rightArrow.height/2);
          check(widget.hoverArmed && widget.scrollDirection===1,"Fresh hover re-arms scrolling after menu closes");
          away();
          widget.applySnapshot(harness.snapshot(12,11,1));
          break;
        case 9:
          check(closeEnough(widget.scrollOffset,widget.maximumOffset),"New focus reveals last column");
          var registeredTiles=fakeBar.clickTargets.filter(function(target){return target.objectName==="layoutTileTarget";});
          check(registeredTiles.length>0 && registeredTiles.every(function(tile){return tile.interactive;}),"Only visible tiles are registered for popup forwarding");
          check(registeredTiles.every(function(tile){return tile.x>=-0.5 && tile.x+tile.width<=widget.viewportWidth+0.5;}),"Forwarded tile hitboxes stay inside viewport");
          var partial=allTiles().filter(function(tile){return tile.x<widget.scrollOffset && tile.x+tile.width>widget.scrollOffset;})[0];
          check(!!partial && registeredTiles.some(function(target){return target.tileItem===partial;}),"Partially visible tile has clipped forwarding target");
          if(partial) {
            var visibleStart=widget.scrollOffset-partial.x;
            check(events.mouseClick(partial,visibleStart+(partial.width-visibleStart)/2,partial.height/2,Qt.RightButton,Qt.NoModifier,1),"QTest partial tile right-click delivered");
            check(widget.lastCommand[1]==="cycle_width" && widget.lastCommand[2]===partial.modelData.address && !widget.menuOpen,"Visible part of clipped tile still cycles its width on real click");
            widget.close();
          }
          widget.applySnapshot(harness.snapshot(12,-1,2));
          break;
        case 10:
          check(closeEnough(widget.scrollOffset,0),"Changing workspace resets offset");
          widget.applySnapshot(harness.snapshot(2,1,2));
          break;
        case 11:
          check(!widget.overflow && closeEnough(widget.scrollOffset,0),"Removing windows clears overflow and clamps scrolling");
          check(fakeBar.clickTargets.indexOf(rightArrow)<0 && fakeBar.clickTargets.indexOf(leftArrow)<0,"Hidden arrows unregister from popup forwarding");
          check(closeEnough(widget.stripWidth,widget.capacity),"Short content retains stable full interaction area");
          check(widget.contentInset>0,"Short content is centered within interaction area");
          if(capturePopup) {
            widget.applySnapshot(harness.snapshot(12,0,3));
            widget.openMenu(rightArrow);
            break;
          }
          harness.stage=13;
          break;
        case 12:
          var popups=widget.resources.filter(function(item){return "contentWidth" in item && "anchorItem" in item && "open" in item;});
          check(popups.length===1 && popups[0].open,"Mode popup actually mapped");
          var shownPopup=popups[0];
          var keys=shownPopup.contentItem[0];
          var card=keys.parent.parent;
          var choices=harness.options();
          check(choices.length===6,"Mapped popup has scrolling, appearance and widget options");
          check(choices.every(function(option){return option.y+option.height<=keys.height;}),"Mode choices fit within popup content bounds");
          check(widget.menuItemChecked(0) && !widget.menuItemChecked(1) && widget.menuItemChecked(2) && !widget.menuItemChecked(3),"Scroll and appearance groups each have exactly one selected choice");
          test.stop();
          card.grabToImage(function(result){
            check(result.saveToFile(Qt.resolvedUrl("mode-popup.png").toString().replace("file://","")),"Mapped mode popup image saved");
            var clickOption=harness.optionHit(choices.filter(function(option){return option.modelData.label==="Scroll on click";})[0]);
            check(events.mouseClick(clickOption,clickOption.width/2,clickOption.height/2,Qt.LeftButton,Qt.NoModifier,1),"QTest mapped popup choice click delivered");
            check(widget.arrowMode==="click" && !widget.menuOpen,"Clicking actual popup option switches and dismisses");
            test.start();
          });
          break;
        case 13:
          panel.implicitWidth=900;
          widget.measureGap();
          widget.applySnapshot(harness.snapshot(3,1,4));
          widget.chooseIndication("tiles");
          Style.cornerRadius=12;
          break;
        case 14:
          check(widget.indicationMode==="tiles" && !widget.overflow,"Three tiled width sizes fit without overflow");
          var paint=harness.surfaces();
          check(paint.length===3 && Math.abs(paint[1].width/paint[0].width-1.5)<0.001 && Math.abs(paint[2].width/paint[0].width-2)<0.001,"Painted tile widths have exact 1:1.5:2 ratios");
          check(paint.every(function(surface){return closeEnough(surface.radius,Math.min(Style.cornerRadius,Style.space(4))) && surface.radius<surface.height/2;}),"Rounded theme produces modest rounded-square tile corners");
          check(harness.underlines().every(function(line){return !line.visible;}),"Tile mode paints no underlines");
          check(Math.abs(paint[0].color.a-paint[1].color.a*0.25)<0.006 && Math.abs(paint[2].color.a-paint[0].color.a)<0.006,"Inactive tiles use one quarter of focused fill alpha");
          check(paint[1].color.a>=0.298 && paint[0].color.a>=0.073,"Active and inactive tiles retain visible translucent fills");
          check(allTiles().every(function(tile){var icon=tile.children.filter(function(child){return "sourceSize" in child;})[0];return icon.width===widget.iconSize && icon.height===widget.iconSize && closeEnough(icon.x,(tile.width-icon.width)/2) && closeEnough(icon.y,(tile.height-icon.height)/2);}),"Tile icons remain normalized and centered in both axes");
          var saved=writes[writes.length-1];
          check(saved.name==="user1.layout-strip" && saved.entry.indicationMode==="tiles" && saved.entry.arrowMode===widget.arrowMode,"Tiles selection persists while preserving arrow mode");
          move(allTiles()[0], allTiles()[0].width/2, widget.barSize/2);
          preview("tiles-rounded.png",function(){Style.cornerRadius=0;});
          break;
        case 15:
          var hovered = harness.surfaces()[0];
          check(hovered.parent.hot && hovered.color.a > hovered.restingFill.a + 0.08, "Hover visibly brightens an inactive tile");
          check(hovered.borderTop >= 1 && JSON.parse(widget.debugState()).hotTile === 0,
            "Hover gives an inactive tile a visible outline and reports its index");
          capture(hostSlot,"tile-hover");
          away();
          check(harness.surfaces().every(function(surface){return surface.radius===0;}),"Zero-radius theme gives tiles square corners");
          preview("tiles-square.png",function(){widget.chooseIndication("underlines");});
          break;
        case 16:
          check(widget.indicationMode==="underlines","Underlines appearance can be restored");
          check(harness.underlines().every(function(line){return line.visible && line.radius===0;}),"Underlines honor zero-radius theme");
          check(harness.surfaces().every(function(surface){return surface.radius===0;}),"Focused underline-mode tile also honors square corners");
          check(harness.surfaces().filter(function(surface){return !surface.parent.focused;}).every(function(surface){return surface.color.a===0;}),"Inactive underline-mode icons have no tile fill");
          var saved=writes[writes.length-1];
          check(saved.entry.indicationMode==="underlines" && saved.entry.arrowMode===widget.arrowMode,"Restoring underlines persists without changing arrow mode");
          preview("underlines-square.png",function(){Style.cornerRadius=12;});
          break;
        case 17:
          check(harness.underlines().every(function(line){return closeEnough(line.radius,line.height/2);}),"Rounded theme restores rounded underlines");
          check(harness.surfaces().every(function(surface){return closeEnough(surface.radius,Math.min(Style.cornerRadius,Style.space(4))) && surface.radius<surface.height/2;}),"Focused underline-mode tile uses modest rounded-square corners");
          preview("underlines-rounded.png");
          break;
        case 18:
          var first=allTiles()[0];
          check(!widget.overflow,"Tile width cycle tested without overflow");
          requestedCommands=[];
          events.mousePress(first,first.width/2,first.height/2,Qt.RightButton,Qt.NoModifier,1);
          check(requestedCommands.length===0,"Right press waits for click release before cycling width");
          events.mouseRelease(first,first.width/2,first.height/2,Qt.RightButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="cycle_width" && widget.lastCommand[2]==="0x1" &&
            widget.lastCommand[4]==="4" && widget.lastCommand[6]===widget.monitorName,"Right click cycles exactly the clicked column in its current workspace");
          check(!widget.menuOpen,"Right click cycles width without a popup");
          requestedCommands=[];
          heldOffset=widget.scrollOffset;
          check(events.mouseWheel(first,first.width/2,first.height/2,Qt.NoButton,Qt.NoModifier,0,-120,1),"QTest tile wheel down delivered");
          check(requestedCommands.length===1 && widget.lastCommand[1]==="cycle_window" && widget.lastCommand[2]==="0x1" &&
            widget.lastCommand[4]==="4" && widget.lastCommand[6]===widget.monitorName && widget.lastCommand[8]==="1",
            "Wheel down advances the centered size cycle on the hovered tile even without overflow");
          check(events.mouseWheel(first,first.width/2,first.height/2,Qt.NoButton,Qt.NoModifier,0,120,1),"QTest tile wheel up delivered");
          check(requestedCommands.length===2 && widget.lastCommand[8]==="-1" && closeEnough(widget.scrollOffset,heldOffset),
            "Wheel up reverses the window cycle without scrolling the strip");
          var wheelEvent={pixelDelta:{x:0,y:0},angleDelta:{x:0,y:-40},inverted:false,buttons:0,accepted:false};
          widget.tileWheel(first.modelData,wheelEvent);
          widget.tileWheel(first.modelData,wheelEvent);
          check(wheelEvent.accepted && requestedCommands.length===2,"Fine wheel movement waits for a complete notch");
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===3 && widget.lastCommand[8]==="1","Fine wheel deltas accumulate into one forward step");
          wheelEvent.pixelDelta.y=-Style.space(30); wheelEvent.angleDelta.y=0;
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===3,"Trackpad movement waits for its threshold");
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===4,"Trackpad threshold advances exactly one step");
          wheelEvent.pixelDelta.y=0; wheelEvent.angleDelta.y=120; wheelEvent.inverted=true;
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===5 && widget.lastCommand[8]==="1","Mouse wheel direction compensates for inverted delivery");
          widget.lastCommand=[widget.helper,"close","0x1"];
          widget.actionBusy=true;
          events.mouseWheel(first,first.width/2,first.height/2,Qt.NoButton,Qt.NoModifier,0,120,1);
          widget.actionBusy=false;
          widget.resizing=true;
          events.mouseWheel(first,first.width/2,first.height/2,Qt.NoButton,Qt.NoModifier,0,120,1);
          widget.resizing=false;
          wheelEvent.buttons=Qt.LeftButton;
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===5 && !widget.pendingWheelSteps.length,
            "Unrelated busy, resize, and held-button input cannot cycle or queue a window");
          requestedCommands=[];
          wheelEvent={pixelDelta:{x:0,y:-15},angleDelta:{x:0,y:-120},inverted:false,buttons:0,accepted:false};
          widget.clearWheelAnchor();
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===1 && widget.lastCommand[8]==="1",
            "Captured Wayland mouse notch with both pixel and angle deltas advances once");
          wheelEvent.pixelDelta.y=15; wheelEvent.angleDelta.y=120;
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===2 && widget.lastCommand[8]==="-1",
            "Hybrid wheel notch reverses once without waiting for pixel accumulation");
          wheelEvent.inverted=true;
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===3 && widget.lastCommand[8]==="1",
            "Hybrid mouse notch respects inverted delivery");
          wheelEvent.inverted=false; wheelEvent.pixelDelta.y=-5; wheelEvent.angleDelta.y=-40;
          widget.clearWheelAnchor();
          widget.tileWheel(first.modelData,wheelEvent);
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===3,"Fine hybrid wheel events retain angle accumulation");
          widget.tileWheel(first.modelData,wheelEvent);
          check(requestedCommands.length===4 && widget.lastCommand[8]==="1",
            "Fine hybrid wheel angles complete one notch");
          var strip=named("layoutStrip");
          check(events.mouseClick(strip,widget.endSpace+2,strip.height/2,Qt.RightButton,Qt.NoModifier,1),"Right-click blank padding delivered");
          check(widget.menuOpen && widget.menuKind==="general" && widget.menuItems.length===6,"Blank padding opens general settings");
          widget.close();
          var firstTarget=fakeBar.clickTargets.filter(function(target){return target.objectName==="layoutTileTarget" && target.tileItem===first;})[0];
          check(fakeBar.clickTargets.indexOf(firstTarget)>fakeBar.clickTargets.indexOf(strip),"App forwarding target outranks broad padding target");
          firstTarget.triggerPress(Qt.RightButton);
          check(widget.lastCommand[1]==="cycle_width" && widget.lastCommand[2]==="0x1" && !widget.menuOpen,"Popup forwarding right-click cycles the addressed column");
          widget.actionBusy=true;
          requestedCommands=[];
          firstTarget.triggerPress(Qt.RightButton);
          check(requestedCommands.length===0 && !widget.pendingFocus,"Busy width cycle is not queued or converted to focus");
          widget.actionBusy=false;
          widget.resizing=true;
          firstTarget.triggerPress(Qt.RightButton);
          check(requestedCommands.length===0,"Forwarded width cycle is suppressed during resize");
          widget.resizing=false;
          requestedCommands=[];
          events.mousePress(first,first.width/2,first.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          check(requestedCommands.length===0,"Middle press waits for click release before closing");
          events.mouseRelease(first,first.width/2,first.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && requestedCommands[0][1]==="close" && requestedCommands[0][2]==="0x1" &&
            requestedCommands[0][4]==="4" && requestedCommands[0][6]===widget.monitorName,
            "Middle click closes exactly the inactive clicked window in its current workspace");
          check(!widget.menuOpen && widget.snapshot.activeAddress==="0x2","Middle close neither focuses the window nor opens a menu");
          firstTarget.triggerPress(Qt.MiddleButton);
          check(requestedCommands.length===1,"Repeated close waits for the addressed app to disappear");
          widget.onBackendActionFinished({ok:false,error:"Window refused close"});
          check(!widget.closeSlots,"A failed request releases the held slots and allows retry");
          requestedCommands=[];
          firstTarget.triggerPress(Qt.MiddleButton);
          check(requestedCommands.length===1 && requestedCommands[0][1]==="close" && requestedCommands[0][2]==="0x1",
            "Popup forwarding middle-click closes the addressed tile once");
          widget.actionBusy=true;
          requestedCommands=[];
          firstTarget.triggerPress(Qt.MiddleButton);
          check(requestedCommands.length===0 && !widget.pendingFocus,"Busy middle close is not queued or converted to focus");
          widget.actionBusy=false;
          widget.resizing=true;
          firstTarget.triggerPress(Qt.MiddleButton);
          check(requestedCommands.length===0,"Forwarded middle close is suppressed during resize");
          widget.resizing=false;
          widget.lastCommand=[];
          away();
          break;
        case 19:
          check(!rightArrow.visible && !leftArrow.visible,"Non-overflow arrows hidden off hover");
          var strip=named("layoutStrip");
          move(strip,strip.width/2,strip.height/2);
          break;
        case 20:
          var activeSurface = harness.surfaces()[1];
          check(activeSurface.parent.hot && activeSurface.color.a > activeSurface.restingFill.a + 0.08,
            "Hover visibly brightens a focused tile in underline mode");
          check(activeSurface.borderTop >= 1 && JSON.parse(widget.debugState()).hotTile === 1,
            "The focused tile also displays a hover outline");
          check(rightArrow.visible && leftArrow.visible && !rightArrow.available && !leftArrow.available,"Hover reveals dim settings arrows with no scrolling available");
          check(closeEnough(widget.stripWidth,widget.capacity),"Hover arrows never change strip width");
          check(events.mouseClick(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.RightButton,Qt.NoModifier,1),"Right click dim arrow delivered");
          check(widget.menuKind==="general" && widget.menuOpen,"Dim arrow still opens general settings");
          widget.chooseMenuItem(5);
          check(widget.menuKind==="regions","Move widget shows section choices");
          widget.chooseMenuItem(3);
          check(widget.menuKind==="positions","Right section shows insertion choices");
          widget.chooseMenuItem(widget.menuItems.length-1);
          check(movedWidget && movedWidget.region==="right" && movedWidget.before==="" && movedWidget.slot===hostSlot,"Move widget uses host persistent API and exact slot");
          priorWidth=widget.stripWidth;
          priorCenter=named("layoutStrip").x+widget.stripWidth/2;
          var edge=named("rightResizeEdge");
          check(edge.cursorShape===Qt.SizeHorCursor && edge.children.length===0,"Resize edges are cursor-only with no painted handles");
          check(events.mousePress(edge,edge.width/2,edge.height/2,Qt.LeftButton,Qt.NoModifier,1),"Resize edge press delivered");
          check(widget.resizing,"Edge press begins resize");
          events.mouseMove(widget,priorCenter+(priorWidth-40)/2,widget.barSize/2,1,Qt.LeftButton,Qt.NoModifier);
          break;
        case 21:
          check(widget.resizing && Math.abs(widget.stripWidth-(priorWidth-40))<1.1,"Resize changes width live");
          check(closeEnough(named("layoutStrip").x+widget.stripWidth/2,priorCenter),"Right-edge resize preserves exact center");
          check(closeEnough(widget.implicitWidth,widget.geometryGap),"Resize preserves host allocation and neighboring positions");
          events.mouseRelease(widget,priorCenter+(priorWidth-40)/2,widget.barSize/2,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.resizing,"Resize release stops resize");
          check(Math.abs(writes[writes.length-1].entry.widthRatio-(priorWidth-40)/widget.geometryGap)<0.005,"Resize persists proportional width once on release");
          var edge=named("leftResizeEdge");
          priorWidth=widget.stripWidth;
          events.mousePress(edge,edge.width/2,edge.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseMove(widget,priorCenter-(priorWidth-20)/2,widget.barSize/2,1,Qt.LeftButton,Qt.NoModifier);
          break;
        case 22:
          check(closeEnough(widget.stripWidth,priorWidth-20) && closeEnough(named("layoutStrip").x+widget.stripWidth/2,priorCenter),"Left edge also resizes symmetrically from center");
          events.mouseRelease(widget,priorCenter-(priorWidth-20)/2,widget.barSize/2,Qt.LeftButton,Qt.NoModifier,1);
          widget.openMenu(named("layoutStrip"));
          widget.chooseMenuItem(4);
          check(closeEnough(widget.stripWidth,widget.capacity),"Reset width restores 85% allocation");
          widget.chooseIndication("tiles");
          widget.applySnapshot(snapshot(3,1,4));
          break;
        case 23:
          // Both boundaries around the source leave it in the same place,
          // including the strip's outside edges for the first and last app.
          for (var sourceIndex=0;sourceIndex<3;sourceIndex++) {
            var source=allTiles()[sourceIndex];
            for (var side=0;side<2;side++) {
              var sourceX=side===0?2:source.width-2;
              var commandCount=requestedCommands.length;
              var label="Source "+sourceIndex+" boundary "+(sourceIndex+side);
              events.mousePress(source,source.width/2,source.height/2,Qt.LeftButton,Qt.NoModifier,1);
              events.mouseMove(source,sourceX,source.height/2,1,Qt.LeftButton,Qt.NoModifier);
              check(widget.dragging && named("dragGhost").visible && widget.dropTarget &&
                widget.dropTarget.boundary===sourceIndex+side && !named("dropMarker").visible,
                label+" hides the no-op insertion marker while retaining the drag ghost");
              var destination=allTiles()[sourceIndex===2?0:2];
              var changePoint=destination.mapToItem(source,sourceIndex===2?2:destination.width-2,destination.height/2);
              events.mouseMove(source,changePoint.x,changePoint.y,1,Qt.LeftButton,Qt.NoModifier);
              check(widget.dropTarget && widget.dropTarget.changed && named("dropMarker").visible,
                label+" shows a marker when moved to a different position");
              events.mouseMove(source,sourceX,source.height/2,1,Qt.LeftButton,Qt.NoModifier);
              check(!named("dropMarker").visible,label+" hides the marker again on return");
              events.mouseRelease(source,sourceX,source.height/2,Qt.LeftButton,Qt.NoModifier,1);
              check(!widget.dragging && requestedCommands.length===commandCount,
                label+" releases without reorder or focus navigation");
            }
          }
          var first=allTiles()[0], last=allTiles()[2];
          priorTile=first;
          priorWidth=widget.lastCommand.length;
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var point=last.mapToItem(first,last.width-2,last.height/2);
          events.mouseMove(first,point.x,point.y,1,Qt.LeftButton,Qt.NoModifier);
          check(widget.dragging && named("dragGhost").visible && named("dropMarker").visible,"Real icon drag shows ghost and insertion marker");
          check(widget.dropTarget && widget.dropTarget.address==="0x3" && widget.dropTarget.side==="after","Insertion targets stable last app address");
          check(widget.lastCommand.length===priorWidth,"Dragging preview sends no desktop action");
          widget.applySnapshot(snapshot(3,2,4));
          check(widget.columns[1].focused && widget.deferredSnapshot!==null,"Polling cannot replace dragged delegate or jump strip");
          events.mouseRelease(first,point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.dragging && widget.lastCommand[1]==="reorder" && widget.lastCommand[2]==="0x1" && widget.lastCommand[4]==="0x3" && widget.lastCommand[6]==="after","Drop emits one addressed reorder without click navigation");
          widget.lastCommand=[];
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseMove(first,first.width/2+10,-30,1,Qt.LeftButton,Qt.NoModifier);
          events.mouseRelease(first,first.width/2+10,-30,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.dragging && widget.lastCommand.length===0,"Dropping outside cancels without navigation");
          widget.applySnapshot(snapshot(12,0,4));
          break;
        case 24:
          widget.setOffset(0,false);
          var first=allTiles()[0];
          priorTile=first;
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var point=named("layoutStrip").mapToItem(first,widget.stripWidth-widget.edgeWidth-2,widget.barSize/2);
          events.mouseMove(first,point.x,point.y,1,Qt.LeftButton,Qt.NoModifier);
          heldOffset=widget.scrollOffset;
          check(widget.dragging,"Drag can reach scroll endcap");
          break;
        case 25:
          check(widget.scrollOffset>heldOffset+10,"Drag near edge autoscrolls strip independently of arrow mode");
          check(widget.lastCommand.length===0,"Edge autoscroll never changes desktop view");
          var point=named("layoutStrip").mapToItem(priorTile,widget.stripWidth/2,-20);
          events.mouseRelease(priorTile,point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.dragging && widget.lastCommand.length===0,"Cancel after edge scroll emits no desktop action");
          var unavailable=snapshot(3,0,4);
          unavailable.reorderAvailable=false;
          widget.applySnapshot(unavailable);
          break;
        case 26:
          var first=allTiles()[0];
          widget.lastCommand=[];
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseMove(first,first.width/2+10,first.height/2,1,Qt.LeftButton,Qt.NoModifier);
          events.mouseRelease(first,first.width/2+10,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.dragging && widget.lastCommand.length===0,"Unavailable drag never falls through to focus click");
          widget.applySnapshot(snapshot(3,0,4));
          break;
        case 27:
          var first=allTiles()[0];
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseMove(first,first.width/2+10,first.height/2,1,Qt.LeftButton,Qt.NoModifier);
          check(widget.dragging,"Secondary-button test begins active drag");
          var count=requestedCommands.length;
          events.mousePress(first,first.width/2+10,first.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          first.triggerPress(Qt.MiddleButton);
          check(widget.dragging && requestedCommands.length===count,"Middle input during drag does not close or cancel the dragged window");
          events.mouseRelease(first,first.width/2+10,first.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          events.mouseRelease(first,first.width/2+10,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===count && !widget.menuOpen,"Releasing the middle/left sequence never closes or focuses a window");
          // TestEvent reports no held buttons after the middle release. Start
          // a separate drag to exercise the existing right-button cancellation.
          events.mousePress(first,first.width/2,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseMove(first,first.width/2+10,first.height/2,1,Qt.LeftButton,Qt.NoModifier);
          events.mousePress(first,first.width/2+10,first.height/2,Qt.RightButton,Qt.NoModifier,1);
          events.mouseRelease(first,first.width/2+10,first.height/2,Qt.RightButton,Qt.NoModifier,1);
          events.mouseRelease(first,first.width/2+10,first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(!widget.dragging && widget.lastCommand.length===0 && !widget.menuOpen,"Right-button cancellation cannot strand drag or trigger menu/click");
          events.mouseClick(first,first.width/2,first.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          check(requestedCommands.length===count+1 && widget.lastCommand[1]==="close" && widget.lastCommand[2]==="0x1",
            "A fresh middle click works after the preceding drag was cancelled");
          widget.lastCommand=[];
          panel.implicitWidth=150;
          break;
        case 28:
          widget.measureGap();
          check(widget.compactStrip && !leftArrow.visible && !rightArrow.visible,"Cramped allocation yields arrow space to apps");
          check(widget.viewportWidth>0 && named("layoutStrip").clip,"Cramped placement keeps usable clipped viewport without overlapping neighbors");
          named("leftResizeEdge").pressed;
          widget.openMenu(named("layoutStrip"));
          check(widget.menuKind==="general" && widget.menuOpen,"Cramped strip still provides settings access");
          var otherOwner={close:function(){}};
          fakeBar.requestPopout(otherOwner);
          check(!widget.menuOpen && fakeBar.activePopout===otherOwner,"Opening another popup dismisses context menu with independent owner");
          fakeBar.releasePopout(otherOwner);
          panel.implicitWidth=900;
          widget.persistSetting("widthRatio",0.85);
          widget.chooseIndication("tiles");
          widget.applySnapshot(snapshot(3,0,10));
          break;
        case 29:
          widget.lastCommand=[];
          priorTile=tileFor("0x2");
          pressPosition=priorTile.mapToItem(widget,priorTile.width/2,priorTile.height/2);
          events.mousePress(priorTile,priorTile.width/2,priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var next=snapshot(3,0,10); next.columns[0].title="Unrelated metadata during press";
          widget.applySnapshot(next);
          check(tileFor("0x2")===priorTile,"Title-only refresh retains the pressed delegate identity");
          break;
        case 30:
          events.mouseRelease(widget,pressPosition.x,pressPosition.y,Qt.LeftButton,Qt.NoModifier,1);
          check(widget.lastCommand[1]==="focus" && widget.lastCommand[2]==="0x2","Release after metadata refresh still focuses the pressed app");
          widget.openMenu(named("layoutStrip"));
          var next=snapshot(3,0,10); next.columns[1].title="Menu target title changed";
          widget.applySnapshot(next);
          break;
        case 31:
          check(widget.menuOpen && widget.menuAnchor===named("layoutStrip") && tileFor("0x2")===priorTile,"Settings menu and tile identity survive metadata refresh across frames");
          check(priorTile.modelData.title==="Menu target title changed","Stable delegate receives updated title data");
          var next=snapshot(3,0,10); next.columns.reverse();
          widget.applySnapshot(next);
          check(tileFor("0x2")===priorTile,"Address-keyed move retains delegates on compositor reorder");
          widget.applySnapshot(snapshot(1,0,10));
          check(widget.menuOpen,"Removing a tile retains the strip settings menu");
          widget.applySnapshot(snapshot(1,0,11));
          check(!widget.menuOpen,"Workspace change dismisses the strip settings menu");
          widget.applySnapshot(snapshot(12,0,10));
          break;
        case 32:
          widget.setOffset(0,false);
          widget.setOffset(200,true);
          var next=snapshot(12,0,10); next.columns[1].title="Metadata during wheel glide";
          widget.applySnapshot(next);
          break;
        case 33:
          check(closeEnough(widget.scrollOffset,200),"Metadata-only refresh does not cancel an active glide destination");
          priorTile=tileFor("0x2");
          widget.applySnapshot({ok:false,error:"Synthetic query failure",columns:[]});
          check(widget.columns.length===12 && tileFor("0x2")===priorTile,"Failed query retains last good data and delegates");
          check(widget.backendStale && widget.queryError==="Synthetic query failure" && named("layoutStatus").visible,"Failed query exposes a visible stale status");
          check(!widget.canReorder,"Stale data disables reorder until recovery");
          widget.applySnapshot(snapshot(12,0,10));
          check(!widget.backendStale && !widget.queryError,"A successful snapshot clears stale status");
          widget.applySnapshot(snapshot(12,6,10));
          break;
        case 34:
          var focus=tileFor("0x7");
          check(focus.x>=widget.scrollOffset-0.6 && focus.x+focus.width<=widget.scrollOffset+widget.viewportWidth+0.6,"Resize begins with focused tile visible");
          widget.beginResize();
          widget.updateResize(Qt.point(widget.resizeCenter+widget.geometryGap*0.30/2,0));
          break;
        case 35:
          var focus=tileFor("0x7");
          check(focus.x>=widget.scrollOffset-0.6 && focus.x+focus.width<=widget.scrollOffset+widget.viewportWidth+0.6,"Shrinking the viewport preserves an already-visible focused tile");
          widget.finishResize(true);
          widget.persistSetting("widthRatio",0.85);
          break;
        case 36:
          widget.setOffset(0,false);
          check(tileFor("0x7").x>widget.viewportWidth,"Manual scrolling may deliberately hide the focused tile");
          widget.beginResize();
          widget.updateResize(Qt.point(widget.resizeCenter+widget.geometryGap*0.30/2,0));
          break;
        case 37:
          check(closeEnough(widget.scrollOffset,0),"Resizing preserves manual scrolling when focus was already hidden");
          widget.finishResize(true);
          widget.lastCommand=[];
          widget.actionBusy=true;
          widget.focusColumn(widget.columns[1]);
          widget.focusColumn(widget.columns[2]);
          var count=requestedCommands.length;
          widget.runAction([widget.helper,"close","0x1","--workspace","10","--monitor",widget.monitorName]);
          check(widget.pendingFocus && widget.pendingFocus[2]==="0x3" && requestedCommands.length===count,"Busy input keeps only the latest focus and never queues close");
          check(named("layoutStatus").visible && widget.statusMessage.indexOf("progress")>=0,"Busy actions expose status feedback");
          widget.onBackendActionFinished({ok:true});
          check(widget.lastCommand[1]==="focus" && widget.lastCommand[2]==="0x3" && !widget.pendingFocus,"Completion dispatches the latest focus once");
          widget.actionBusy=true;
          widget.focusColumn(widget.columns[1]);
          widget.applySnapshot(snapshot(3,0,11));
          count=requestedCommands.length;
          widget.onBackendActionFinished({ok:true});
          check(!widget.pendingFocus && requestedCommands.length===count,"Workspace change discards a stale queued focus");
          widget.persistSetting("widthRatio",0.85);
          widget.applySnapshot(snapshot(12,0,11));
          widget.chooseMode("click");
          break;
        case 38:
          widget.setOffset(0,false);
          events.mouseClick(rightArrow,rightArrow.width/2,rightArrow.height/2,Qt.LeftButton,Qt.NoModifier,1);
          break;
        case 39:
          check(closeEnough(widget.scrollOffset,widget.iconSize*3),"A short arrow click advances exactly one step without a hold increment");
          widget.setOffset(0,false);
          var next=snapshot(12,0,12); next.columns[0].size="large";
          widget.applySnapshot(next);
          break;
        case 40:
          var first=tileFor("0x1");
          pressPosition=first.mapToItem(widget,first.width-2,first.height/2);
          move(widget,pressPosition.x,pressPosition.y);
          requestedCommands=[];
          events.mouseWheel(widget,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(widget.lastCommand[2]==="0x1" && widget.lastCommand[8]==="1","Wheel down targets the wide tile under the pointer");
          var next=snapshot(12,0,12); next.columns[0].cycled=true;
          widget.applySnapshot(next);
          break;
        case 41:
          events.mouseWheel(widget,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,120,1);
          check(requestedCommands.length===2 && widget.lastWheel.address==="0x2" &&
            widget.lastCommand[2]==="0x1" && widget.lastCommand[8]==="-1",
            "After tile shrink, wheel up delivered to its neighbor reverses the original target");
          var second=tileFor("0x2");
          move(second,second.width/4,second.height/2);
          events.mouseWheel(second,second.width/4,second.height/2,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(widget.lastCommand[2]==="0x2","Moving the pointer selects a new wheel target");
          away();
          widget.clearWheelAnchor();
          panel.implicitWidth=900;
          widget.persistSetting("widthRatio",0.85);
          widget.chooseIndication("tiles");
          widget.applySnapshot(stackSnapshot(0));
          break;
        case 42:
          priorTile=tileFor("0xa");
          var badge=childNamed(priorTile,"stackBadge");
          check(allTiles().length===3 && priorTile.memberCount===3 && badge.visible,"A stacked column is one tile with a three-window badge");
          check(closeEnough(priorTile.width,tileFor("0x2").width),"Stack and singleton of equal column width occupy equal strip width");
          check(childNamed(tileFor("0x3"),"floatingMarker").visible && !childNamed(priorTile,"floatingMarker").visible,
            "Only floating windows receive the outlined window marker");
          var floatingTile=tileFor("0x3");
          check(widget.canReorder && !widget.beginDrag(floatingTile.modelData,Qt.point(0,0)),
            "A floating app leaves tiled reordering available but cannot be dragged itself");
          requestedCommands=[];
          events.mousePress(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var point=floatingTile.mapToItem(priorTile,2,floatingTile.height/2);
          events.mouseMove(priorTile,point.x,point.y,1,Qt.LeftButton,Qt.NoModifier);
          check(widget.dragging && named("dropMarker").visible && !priorTile.hot,"Mixed workspace drag shows marker and clears hover");
          events.mouseRelease(priorTile,point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="reorder" && widget.lastCommand[2]==="0xa" && widget.lastCommand[4]==="0x2" && widget.lastCommand[6]==="after",
            "Drop beside a floating tile addresses the last tiled column");
          var mainTarget=fakeBar.clickTargets.filter(function(target){return target.objectName==="layoutTileTarget" && target.tileItem===priorTile;})[0];
          check(fakeBar.clickTargets.indexOf(badgeTarget(priorTile))>fakeBar.clickTargets.indexOf(mainTarget),"Stack badge forwarding outranks its containing tile");
          requestedCommands=[];
          events.mouseClick(priorTile,badge.x+badge.width/2,priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(widget.menuOpen && widget.menuKind==="stack" && requestedCommands.length===0,"Clicking the stack badge opens members without focusing a window");
          check(widget.menuItems.map(function(item){return item.address;}).join(",")==="0xa,0xb,0xc","Stack popup preserves top-to-bottom member order");
          check(fakeBar.activePopout===popup().coordinatorKey,"Stack popup participates in the host popup coordinator");
          capture(hostSlot,"stack-tiles");
          break;
        case 43:
          var choices=options();
          check(choices.length===3 && choices[0].modelData.label==="Top · Browser" && choices[2].modelData.label==="Bottom · Notes","Actual stack rows show current window titles in layout order");
          capture(popup().contentItem[0].parent.parent,"stack-menu");
          break;
        case 44:
          var row=optionHit(options()[2]);
          events.mouseClick(row,row.width/2,row.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(widget.lastCommand[1]==="focus" && widget.lastCommand[2]==="0xc" && !widget.menuOpen,"Clicking a real popup row focuses that member and dismisses");
          widget.applySnapshot(stackSnapshot(2));
          check(tileFor("0xc")===priorTile && priorTile.modelData.title==="Bottom · Notes","Changing the stack representative updates its icon/title without recreating its tile");
          events.mouseClick(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(widget.lastCommand[1]==="focus" && widget.lastCommand[2]==="0xc","Main icon click focuses the current representative");
          badgeTarget(priorTile).triggerPress(Qt.MiddleButton);
          check(widget.lastCommand[1]==="close" && widget.lastCommand[2]==="0xc","Forwarded middle click on a stack badge closes only the current member");
          var next=stackSnapshot(1,2);
          widget.applySnapshot(next);
          check(tileFor("0xb")===priorTile && priorTile.memberCount===2,"Closing a representative preserves its surviving column tile and updates count");
          badgeTarget(priorTile).triggerPress(Qt.LeftButton);
          check(widget.menuOpen && widget.menuItems.length===2,"Forwarded badge input opens the current surviving stack");
          break;
        case 45:
          var closeControl=childNamed(options()[0],"stackMemberClose");
          requestedCommands=[];
          events.mouseClick(closeControl,closeControl.width/2,closeControl.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="close" && widget.lastCommand[2]==="0xa" && !widget.menuOpen,
            "Stack row close control closes that exact member without focusing it");
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          var next=stackSnapshot(0,2);
          next.columns[0].members[1].title="Updated second window";
          widget.applySnapshot(next);
          check(widget.menuOpen && widget.menuAnchor===badgeTarget(priorTile) && tileFor("0xa")===priorTile,
            "Representative metadata changes preserve the open stack popup and anchor");
          check(widget.menuItems[1].label==="Updated second window" && widget.menuCursor===1,
            "Open stack popup refreshes titles and preserves the selected member by address");
          badgeTarget(priorTile).triggerPress(Qt.LeftButton);
          check(!widget.menuOpen,"Clicking the same stack badge toggles its popup closed");
          var badge=childNamed(priorTile,"stackBadge");
          requestedCommands=[];
          events.mouseWheel(priorTile,badge.x+badge.width/2,priorTile.height/2,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="cycle_window" && widget.lastCommand[2]==="0xa","Wheel over badge preserves the representative window cycle");
          badgeTarget(priorTile).triggerPress(Qt.RightButton);
          check(widget.lastCommand[1]==="cycle_width" && widget.lastCommand[2]==="0xa","Right click over badge preserves column width cycling");
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          widget.applySnapshot(stackSnapshot(0,1));
          check(!widget.menuOpen && !childNamed(priorTile,"stackBadge").visible && !badgeTarget(priorTile),
            "Removing the last other member dismisses popup and unregisters its badge target");
          widget.applySnapshot(stackSnapshot(0));
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          widget.onBackendError("Disconnected while stack menu was open");
          check(!widget.menuOpen,"Stale backend data dismisses stack choices");
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          check(!widget.menuOpen,"Stale stack data cannot reopen member actions");
          widget.applySnapshot(stackSnapshot(0));
          widget.chooseIndication("underlines");
          break;
        case 46:
          capture(hostSlot,"stack-underlines");
          break;
        case 47:
          widget.chooseIndication("tiles");
          widget.applySnapshot(stackSnapshot(0,3,false));
          requestedCommands=[];
          var first=tileFor("0xa"), last=tileFor("0x2");
          events.mousePress(first,Style.space(8),first.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var point=last.mapToItem(first,last.width-2,last.height/2);
          events.mouseMove(first,point.x,point.y,1,Qt.LeftButton,Qt.NoModifier);
          check(widget.dragging,"Dragging stack icon begins whole-column reorder");
          widget.applySnapshot(stackSnapshot(1,3,false));
          check(widget.dragging && widget.deferredSnapshot!==null,"Changing the stack representative during drag does not cancel the column grab");
          events.mouseRelease(first,point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="reorder" && widget.lastCommand[2]==="0xa" && widget.lastCommand[4]==="0x3" && widget.lastCommand[6]==="before",
            "Dropping stack emits one addressed column reorder and no member focus");
          widget.applySnapshot(stackSnapshot(1));
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          var otherOwner={close:function(){}};
          fakeBar.requestPopout(otherOwner);
          check(!widget.menuOpen && fakeBar.activePopout===otherOwner,"Another popup dismisses the stack member list");
          fakeBar.releasePopout(otherOwner);
          panel.implicitWidth=240;
          break;
        case 48:
          widget.measureGap();
          widget.setOffset(priorTile.width-Style.space(8),false);
          var target=badgeTarget(priorTile);
          check(target && target.x>=0 && target.x+target.width<=widget.viewportWidth && target.width<childNamed(priorTile,"stackBadge").width,
            "Partially clipped badge forwards only its visible hit area");
          target.triggerPress(Qt.LeftButton);
          check(widget.menuOpen && widget.menuAnchor===target,"Visible portion of a clipped stack badge can open its list");
          widget.setOffset(priorTile.width+widget.itemGap,false);
          check(!badgeTarget(priorTile) && !widget.menuOpen,"Fully clipped badge unregisters from popup forwarding and closes its menu");
          widget.setOffset(0,false);
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          widget.applySnapshot(snapshot(1,0,14));
          check(!widget.menuOpen,"Workspace change dismisses a stack popup");
          panel.implicitWidth=900;
          widget.applySnapshot(stackSnapshot(0));
          break;
        case 49:
          priorTile=tileFor("0xa");
          requestedCommands=[];
          events.mousePress(priorTile,Style.space(8),priorTile.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          widget.applySnapshot(stackSnapshot(1));
          check(tileFor("0xb")===priorTile,"Representative change during a press retains the grabbed tile");
          events.mouseRelease(priorTile,Style.space(8),priorTile.height/2,Qt.MiddleButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="close" && widget.lastCommand[2]==="0xa",
            "Middle release closes the pressed member even if its sibling becomes representative during the press");
          requestedCommands=[];
          events.mousePress(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          widget.applySnapshot(stackSnapshot(2));
          events.mouseRelease(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="focus" && widget.lastCommand[2]==="0xb",
            "Main icon click preserves the pressed member across representative changes");
          widget.applySnapshot(stackSnapshot(0));
          away();
          widget.clearWheelAnchor();
          break;
        case 50:
          pressPosition=priorTile.mapToItem(widget,Style.space(8),priorTile.height/2);
          move(widget,pressPosition.x,pressPosition.y);
          requestedCommands=[];
          events.mouseWheel(widget,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(requestedCommands.length===1 && widget.lastCommand[2]==="0xa","Stack wheel initially cycles its representative window");
          var next=stackSnapshot(1);
          next.columns[0].members.shift();
          next.columns[0].memberCount=2;
          next.columns.splice(1,0,{columnId:"float-a",address:"0xa",class:"google-chrome",title:"Floated stack member",
            size:"small",floating:true,focused:false,members:[{address:"0xa",class:"google-chrome",title:"Floated stack member",floating:true}]});
          widget.applySnapshot(next);
          break;
        case 51:
          events.mouseWheel(widget,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(requestedCommands.length===2 && widget.lastCommand[2]==="0xa",
            "Next stationary-pointer notch follows the same window after it floats out of a stack");
          widget.applySnapshot(stackSnapshot(0));
          priorTile=tileFor("0xa");
          widget.openStack(badgeTarget(priorTile),priorTile.modelData);
          break;
        case 52:
          requestedCommands=[];
          var row=optionHit(options()[0]);
          var point=row.mapToItem(popup().contentItem[0],row.width/2,row.height/2);
          events.mousePress(row,row.width/2,row.height/2,Qt.LeftButton,Qt.NoModifier,1);
          var next=stackSnapshot(1);
          next.columns[0].members.shift();
          next.columns[0].memberCount=2;
          widget.applySnapshot(next);
          events.mouseRelease(popup().contentItem[0],point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===0,"Removing a member during its popup press never focuses the row that takes its place");
          widget.closeStackMember("0xa");
          check(requestedCommands.length===0,"Popup member actions reject an address no longer present in that column");
          widget.close();
          widget.applySnapshot(stackSnapshot(0,3,false));
          break;
        case 53:
          priorTile=tileFor("0xa");
          requestedCommands=[];
          events.mousePress(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          widget.applySnapshot(stackSnapshot(1,3,false));
          var last=tileFor("0x2");
          var point=last.mapToItem(priorTile,last.width-2,last.height/2);
          events.mouseMove(priorTile,point.x,point.y,1,Qt.LeftButton,Qt.NoModifier);
          check(widget.dragging && widget.dropTarget!==null,"A representative change before the drag threshold still resolves the pressed member's column");
          events.mouseRelease(priorTile,point.x,point.y,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="reorder" && widget.lastCommand[2]==="0xa",
            "Stack drag preserves the original pressed member across pre-drag focus changes");
          widget.applySnapshot(snapshot(3,0,"special:qconsole"));
          break;
        case 54:
          check(widget.lastWorkspace==="special:qconsole", "Special workspace retains its addressable identity");
          requestedCommands=[];
          priorTile=tileFor("0x1");
          events.mouseWheel(priorTile,Style.space(8),priorTile.height/2,Qt.NoButton,Qt.NoModifier,0,-120,1);
          check(widget.wheelAnchorWorkspace==="special:qconsole", "Stationary wheel target retains special workspace identity");
          check(requestedCommands.length===1 && widget.lastCommand[widget.lastCommand.indexOf("--workspace")+1]==="special:qconsole", "Special workspace wheel addresses the intended workspace");
          widget.beginDrag(widget.columns[0],Qt.point(widget.stripWidth-2,widget.barSize/2));
          check(widget.dragWorkspace==="special:qconsole", "Drag retains special workspace identity");
          widget.cancelDrag();
          harness.hostPlaced=false;
          break;
        case 55:
          check(widget.pointerLayer===null,"An unplaced widget releases its pointer layer");
          check((pooledHost ? widgetArea.z : loader.z)===0,"Unplacing restores the previous host branch stacking");
          harness.hostPlaced=true;
          break;
        case 56:
          check(widget.pointerLayer===(pooledHost ? widgetArea : loader),"Reclaiming a widget finds its current slot branch");
          check((pooledHost ? widgetArea.z : loader.z)>modulePointer.z,"Reclaiming restores input above the host overlay");
          requestedCommands=[];
          priorTile=tileFor("0x1");
          events.mousePress(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          events.mouseRelease(priorTile,Style.space(8),priorTile.height/2,Qt.LeftButton,Qt.NoModifier,1);
          check(requestedCommands.length===1 && widget.lastCommand[1]==="focus" && hostPresses===0,
            "Real left click remains addressed and bypasses host dragging after reclaim");
          // The middle tile is wide and the next two tiles are narrower.
          away();
          panel.implicitWidth=1080;
          widget.persistSetting("widthRatio",0.85);
          widget.chooseIndication("tiles");
          widget.applySnapshot(snapshot(5,2,16));
          break;
        case 57:
          requestedCommands=[];
          var wide=tileFor("0x3");
          priorCenter=tileLeft("0x1");
          priorWidth=tileLeft("0x2");
          heldOffset=tileLeft("0x3");
          pressPosition=wide.mapToItem(widget.viewportItem,wide.width-3,wide.height/2);
          check(!widget.overflow && pressPosition.x<widget.viewportWidth &&
            pressPosition.x-heldOffset>tileFor("0x4").width+widget.itemGap,
            "Close starts near the wide tile's right edge beyond the narrower successor's normal width");
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          middleAtPointer("0x3");
          test.interval=95;
          var next=snapshot(5,3,16);
          next.columns.splice(2,1);
          widget.applySnapshot(next);
          break;
        case 58:
          check(closeEnough(tileLeft("0x1"),priorCenter) && closeEnough(tileLeft("0x2"),priorWidth),
            "Closing a focused middle tile leaves both left neighbors stationary");
          check(closeEnough(tileLeft("0x4"),heldOffset) && tileLeft("0x4")+tileFor("0x4").width>pressPosition.x,
            "The narrower successor fills the vacated slot through the original pointer position");
          middleAtPointer("0x4");
          var next=snapshot(5,4,16);
          next.columns.splice(2,2);
          widget.applySnapshot(next);
          break;
        case 59:
          check(closeEnough(tileLeft("0x5"),heldOffset) && closeEnough(tileLeft("0x2"),priorWidth),
            "A second removal preserves slot positions through focus changes");
          middleAtPointer("0x5");
          widget.applySnapshot(snapshot(2,1,16));
          break;
        case 60:
          check(closeEnough(tileLeft("0x1"),priorWidth) && closeEnough(tileLeft("0x2"),heldOffset),
            "Closing the trailing tile after middle closes advances the previous app by one slot");
          middleAtPointer("0x2");
          widget.applySnapshot(snapshot(1,0,16));
          break;
        case 61:
          priorCenter=tileLeft("0x1");
          check(closeEnough(priorCenter,heldOffset) &&
            tileFor("0x1").width>widget.tileWidth(widget.columns[0]) &&
            priorCenter+tileFor("0x1").width>pressPosition.x,
            "The last narrow survivor retains the original wide middle slot through its far-right edge");
          check(requestedCommands.length===4 && !!widget.closeSlots,
            "The last app stays under the stationary pointer until another click or hover exit");
          away();
          test.interval=65;
          break;
        case 62:
          check(closeEnough(tileLeft("0x1"),priorCenter),"A brief pointer exit does not recenter the survivors");
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          test.interval=220;
          break;
        case 63:
          check(closeEnough(tileLeft("0x1"),priorCenter),"Returning before the debounce expires cancels the pending recenter");
          away();
          break;
        case 64:
          check(!widget.closeSlots,"The closing layout ends after a sustained exit");
          break;
        case 65:
          check(closeEnough(tileLeft("0x1")*2+tileFor("0x1").width,widget.viewportWidth),
            "After leaving the strip, the remaining group centers in its viewport");
          widget.applySnapshot(snapshot(12,10,17));
          break;
        case 66:
          widget.setOffset(widget.maximumOffset,false);
          check(widget.overflow && widget.maximumOffset>tileFor("0xb").width,
            "Overflow close starts at the far-right scroll limit");
          requestedCommands=[];
          priorCenter=tileLeft("0xa");
          heldOffset=tileLeft("0xb");
          pressPosition=tileFor("0xb").mapToItem(widget.viewportItem,Style.space(12),widget.barSize/2);
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          middleAtPointer("0xb");
          var next=snapshot(12,0,17);
          next.columns.splice(10,1);
          widget.applySnapshot(next);
          break;
        case 67:
          check(closeEnough(tileLeft("0xa"),priorCenter) && closeEnough(tileLeft("0xc"),heldOffset),
            "At the end of an overflowing strip neither new scroll bounds nor distant focus move the close target");
          middleAtPointer("0xc");
          widget.applySnapshot(snapshot(10,0,17));
          break;
        case 68:
          check(closeEnough(tileLeft("0xa"),heldOffset),"Scrolling back from the trailing end preserves the target while overflowing");
          middleAtPointer("0xa");
          widget.applySnapshot(snapshot(9,0,17));
          away();
          break;
        case 69:
          break;
        case 70:
          check(widget.scrollOffset>=0 && widget.scrollOffset<=widget.maximumOffset+0.6 &&
            tileLeft("0x1")>=-0.6,
            "Leaving overflow restores valid scroll bounds and reveals the new focus");
          var currentTile=tileFor("0x1");
          pressPosition=currentTile.mapToItem(widget.viewportItem,currentTile.width/2,currentTile.height/2);
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          middleAtPointer("0x1");
          widget.applySnapshot(snapshot(3,1,19));
          check(!widget.closeSlots,"Workspace changes discard held close positions");
          var even=snapshot(4,3,20);
          even.columns.forEach(function(c) { c.size="small"; });
          widget.applySnapshot(even);
          break;
        case 71:
          requestedCommands=[];
          var lastTile=tileFor("0x4");
          heldOffset=tileLeft("0x4");
          priorWidth=lastTile.width;
          pressPosition=lastTile.mapToItem(widget.viewportItem,lastTile.width-3,widget.barSize/2);
          check(heldOffset>widget.viewportWidth/2 && pressPosition.x<widget.viewportWidth,
            "The trailing slot starts entirely to the right of the viewport center");
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          middleAtPointer("0x4");
          var even=snapshot(3,2,20);
          even.columns.forEach(function(c) { c.size="small"; });
          widget.applySnapshot(even);
          break;
        case 72:
          check(closeEnough(tileLeft("0x3"),heldOffset),
            "Closing the rightmost app advances its predecessor into the same slot");
          middleAtPointer("0x3");
          var even=snapshot(2,1,20);
          even.columns.forEach(function(c) { c.size="small"; });
          widget.applySnapshot(even);
          break;
        case 73:
          check(closeEnough(tileLeft("0x2"),heldOffset) && tileLeft("0x1")>widget.viewportWidth/2,
            "The whole remaining row can move past center without losing the stationary close target");
          middleAtPointer("0x2");
          widget.applySnapshot(snapshot(1,0,20));
          break;
        case 74:
          check(closeEnough(tileLeft("0x1"),heldOffset) && closeEnough(tileFor("0x1").width,priorWidth),
            "The final app occupies the original rightmost slot at the same width");
          middleAtPointer("0x1");
          widget.applySnapshot(snapshot(0,-1,20));
          break;
        case 75:
          check(!widget.columns.length && !allTiles().length,
            "Closing through the final app removes every visible tile");
          events.mouseClick(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.MiddleButton,Qt.NoModifier,1);
          check(requestedCommands.length===4,
            "An extra stationary click on the empty strip issues no further close");
          away();
          var wide=snapshot(1,0,21);
          wide.columns[0].size="large";
          widget.applySnapshot(wide);
          break;
        case 76:
          requestedCommands=[];
          var first=tileFor("0x1");
          pressPosition=first.mapToItem(widget.viewportItem,first.width-3,first.height/2);
          move(widget.viewportItem,pressPosition.x,pressPosition.y);
          events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,-120,1);
          widget.actionBusy=true;
          widget.applySnapshot(snapshot(1,0,21));
          test.interval=95;
          break;
        case 77:
          events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,120,1);
          check(!widget.lastWheel.address && requestedCommands.length===1 && widget.pendingWheelSteps.length===1,
            "A busy reversal over newly blank space waits for the in-flight resize");
          widget.onBackendActionFinished({ok:true});
          break;
        case 78:
          check(requestedCommands.length===2 && widget.lastCommand[2]==="0x1" && widget.lastCommand[8]==="-1",
            "A queued wheel up still reaches the original window after shrink");
          requestedCommands=[];
          for (var step=0;step<4;step++) {
            events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,step===3?120:-120,1);
            widget.actionBusy=true;
          }
          check(requestedCommands.length===1 && widget.pendingWheelSteps.length===3,
            "A rapid three-notch down burst and reversal start only one RPC at a time");
          widget.onBackendActionFinished({ok:true});
          break;
        case 79:
        case 80:
          widget.actionBusy=true;
          widget.onBackendActionFinished({ok:true});
          break;
        case 81:
          check(requestedCommands.length===4 &&
            requestedCommands.every(function(c){return c[1]==="cycle_window" && c[2]==="0x1";}) &&
            requestedCommands.map(function(c){return c[8];}).join(",")==="1,1,1,-1",
            "Three downs and a final up dispatch once each in arrival order on the same tile");
          widget.actionBusy=true;
          for (var step=0;step<10;step++)
            events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,-120,1);
          events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,120,1);
          check(widget.pendingWheelSteps.length===6 && widget.pendingWheelSteps[5]===-1,
            "The bounded wheel backlog preserves a final reversal");
          widget.onBackendActionFinished({ok:false,error:"Synthetic resize failure"});
          check(!widget.pendingWheelSteps.length,"A failed resize discards pending wheel steps");
          widget.actionError="";
          widget.actionBusy=true;
          events.mouseWheel(widget.viewportItem,pressPosition.x,pressPosition.y,Qt.NoButton,Qt.NoModifier,0,120,1);
          check(widget.pendingWheelSteps.length===1,"A fresh reversal can wait for an active resize");
          widget.applySnapshot(snapshot(1,0,22));
          widget.onBackendActionFinished({ok:true});
          break;
        case 82:
          check(requestedCommands.length===4 && !widget.pendingWheelSteps.length,
            "Changing workspaces discards queued wheel actions even when an address matches");
          away();
          finish();
          break;
        }
      } catch(error) {
        console.error("HARNESS_ERROR",String(error),error.stack||"");
        test.stop();
        Qt.quit();
      }
    }
  }
  Timer { interval:25000; running:true; onTriggered:{console.error("HARNESS_TIMEOUT");Qt.quit();} }
}

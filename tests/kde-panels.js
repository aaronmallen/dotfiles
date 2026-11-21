const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const script = fs.readFileSync(
  `${__dirname}/../home/.chezmoitemplates/kde-panels.js`,
  "utf8",
);

for (const screenCount of [1, 3]) {
  const panels = [];
  const output = [];
  let nextId = 1;
  let simulateMove = true;
  class Panel {
    constructor() {
      this.items = [];
      this.config = {};
      panels.push(this);
    }
    writeConfig(key, value) {
      this.config[key] = value;
    }
    widgets() {
      return [...this.items];
    }
    addWidget(type) {
      const widget =
        typeof type === "string"
          ? {
              id: nextId++,
              type,
              config: {},
              writeConfig(key, value) {
                this.config[key] = value;
              },
              remove() {
                this.panel.items.splice(this.panel.items.indexOf(this), 1);
              },
              set index(index) {
                this.remove();
                this.panel.items.splice(
                  Math.min(index, this.panel.items.length - 1),
                  0,
                  this,
                );
              },
              get index() {
                return this.moved && simulateMove
                  ? -1
                  : this.panel.items.indexOf(this);
              },
            }
          : type;
      if (widget.panel) {
        widget.remove();
        widget.moved = true;
      }
      widget.panel = this;
      this.items.push(widget);
      return widget;
    }
  }
  const bottom = new Panel();
  bottom.screen = 0;
  bottom.location = "bottom";
  for (const type of [
    "kickoff",
    "pager",
    "icontasks",
    "marginsseparator",
    "systemtray",
    "digitalclock",
    "showdesktop",
  ]) {
    bottom.addWidget(`org.kde.plasma.${type}`);
  }
  const clock = bottom.items.find((w) => w.type.endsWith("digitalclock"));
  const tray = bottom.items.find((w) => w.type.endsWith("systemtray"));
  clock.config.dateFormat = "isoDate";
  tray.config.extraItems = "org.kde.plasma.bluetooth";
  const context = vm.createContext({
    Panel,
    panels: () => panels,
    screenCount,
    print: (message) => output.push(message),
  });
  for (let run = 0; run < 2; run++) {
    vm.runInContext(script, context);
    assert.equal(panels.length, screenCount * 2);
    for (let screen = 0; screen < screenCount; screen++) {
      const dock = panels.find(
        (p) => p.screen === screen && p.location === "bottom",
      );
      const top = panels.find(
        (p) => p.screen === screen && p.location === "top",
      );
      assert.equal(dock.items.length, 1);
      assert.equal(dock.items[0].type, "org.kde.plasma.icontasks");
      assert.equal(dock.items[0].config.launchers.length, 0);
      assert.equal(dock.items[0].config.showOnlyCurrentScreen, true);
      assert.equal(dock.items[0].config.showOnlyCurrentDesktop, false);
      assert.equal(dock.hiding, "autohide");
      assert.equal(dock.lengthMode, "fit");
      assert.equal(dock.alignment, "center");
      assert.equal(dock.floating, true);
      assert.deepEqual(
        top.items.map((w) => w.type),
        ["panelspacer", "digitalclock", "panelspacer", "systemtray"].map(
          (name) => `org.kde.plasma.${name}`,
        ),
      );
      assert.equal(top.hiding, "none");
      assert.equal(top.lengthMode, "fill");
      assert.equal(top.items[0].config.expanding, true);
      assert.equal(top.items[2].config.expanding, true);
    }
    assert.equal(clock.panel.location, "top");
    assert.equal(tray.panel.location, "top");
    assert.equal(clock.config.dateFormat, "isoDate");
    assert.equal(tray.config.extraItems, "org.kde.plasma.bluetooth");
    assert.deepEqual(output, ["restart-plasmashell"]);
    assert.equal(
      clock.panel.config.AppletOrder,
      clock.panel.items.map((w) => w.id).join(";"),
    );
    simulateMove = false;
  }
}

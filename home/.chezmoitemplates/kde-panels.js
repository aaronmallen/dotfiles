function panelAt(screen, location) {
  var panel = panels().filter(function (candidate) {
    return candidate.screen === screen && candidate.location === location;
  })[0];
  if (!panel) {
    panel = new Panel();
    panel.screen = screen;
    panel.location = location;
  }
  return panel;
}

function widgetIn(panel, type) {
  return panel.widgets().filter(function (widget) {
    return widget.type === type;
  })[0];
}

var restart = false;
for (var screen = 0; screen < screenCount; screen++) {
  var dock = panelAt(screen, "bottom");
  var top = panelAt(screen, "top");
  top.height = 32;
  top.lengthMode = "fill";
  top.hiding = "none";
  top.floating = false;

  var clock = widgetIn(top, "org.kde.plasma.digitalclock");
  if (!clock) {
    clock = top.addWidget(
      widgetIn(dock, "org.kde.plasma.digitalclock") ||
        "org.kde.plasma.digitalclock",
    );
  }
  var tray = widgetIn(top, "org.kde.plasma.systemtray");
  if (!tray) {
    tray = top.addWidget(
      widgetIn(dock, "org.kde.plasma.systemtray") ||
        "org.kde.plasma.systemtray",
    );
  }
  var spacers = top.widgets().filter(function (widget) {
    return widget.type === "org.kde.plasma.panelspacer";
  });
  while (spacers.length < 2) {
    spacers.push(top.addWidget("org.kde.plasma.panelspacer"));
  }
  spacers.slice(0, 2).forEach(function (spacer) {
    spacer.currentConfigGroup = ["General"];
    spacer.writeConfig("expanding", true);
  });
  [tray, spacers[1], clock, spacers[0]].forEach(function (widget) {
    widget.index = 0;
  });
  if (clock.index < 0 || tray.index < 0) {
    top.currentConfigGroup = ["General"];
    top.writeConfig(
      "AppletOrder",
      [spacers[0].id, clock.id, spacers[1].id, tray.id].join(";"),
    );
    restart = true;
  }

  var tasks =
    widgetIn(dock, "org.kde.plasma.icontasks") ||
    dock.addWidget("org.kde.plasma.icontasks");
  tasks.currentConfigGroup = ["General"];
  tasks.writeConfig("launchers", []);
  tasks.writeConfig("showOnlyCurrentScreen", true);
  tasks.writeConfig("showOnlyCurrentDesktop", false);
  dock.widgets().forEach(function (widget) {
    if (widget.id !== tasks.id) {
      widget.remove();
    }
  });
  dock.alignment = "center";
  dock.offset = 0;
  dock.height = 56;
  dock.lengthMode = "fit";
  dock.hiding = "autohide";
  dock.floating = true;
}
if (restart) {
  print("restart-plasmashell");
}

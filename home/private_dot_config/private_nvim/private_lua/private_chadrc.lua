local M = {}

M.base46 = {
  theme = "monokai_pro_spectrum",
  hl_override = {
    ColorColumn = { bg = "black2" },
  },
  hl_add = {
    RainbowDelimiterRed = { fg = "red" },
    RainbowDelimiterYellow = { fg = "yellow" },
    RainbowDelimiterBlue = { fg = "blue" },
    RainbowDelimiterOrange = { fg = "orange" },
    RainbowDelimiterGreen = { fg = "green" },
    RainbowDelimiterViolet = { fg = "purple" },
  },
}

return M

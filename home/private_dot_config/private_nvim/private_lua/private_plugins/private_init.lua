return {
  { "folke/which-key.nvim", lazy = false },

  {
    "stevearc/conform.nvim",
    opts = require "configs.conform",
  },

  {
    "neovim/nvim-lspconfig",
    dependencies = { "b0o/schemastore.nvim" },
    config = function()
      require "configs.lspconfig"
    end,
  },

  {
    "nvim-tree/nvim-tree.lua",
    opts = {
      filters = {
        git_ignored = false,
        custom = { "^\\.git$", "^\\.jj$", "^\\.DS_Store$" },
      },
      renderer = {
        icons = { glyphs = { git = { ignored = "" } } },
      },
    },
  },
}

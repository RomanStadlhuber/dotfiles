-- CMake: configure, build, and keep compile_commands.json up to date for clangd.
-- Default build folder: build/. A project's .nvim.lua can change it with
-- vim.g.cmake_build_dir = '<dir>' (relative to the project root).
return {
  'Civitasv/cmake-tools.nvim',
  dependencies = { 'nvim-lua/plenary.nvim' },
  ft = { 'c', 'cpp', 'cmake' },
  cmd = { 'CMakeGenerate', 'CMakeBuild', 'CMakeRun', 'CMakeSelectBuildType' },
  -- opts as a function: reads vim.g after .nvim.lua (exrc) ran
  opts = function()
    return {
      cmake_build_directory = vim.g.cmake_build_dir or 'build',
    }
  end,
}

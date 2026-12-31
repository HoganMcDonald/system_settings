hs.window.animationDuration = 0

require('scratchpad').start()

-- ~/.hammerspoon is a symlink; FSEvents only fires on the resolved path.
ConfigWatcher = hs.pathwatcher
  .new(hs.fs.pathToAbsolute(hs.configdir), function(files)
    for _, file in ipairs(files) do
      if file:sub(-4) == '.lua' then
        hs.reload()
        return
      end
    end
  end)
  :start()

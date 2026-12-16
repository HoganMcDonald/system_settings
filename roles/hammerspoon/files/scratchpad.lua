local M = {}

local NOTE_DIR = os.getenv 'HOME' .. '/notes'
local NOTE_PATH = NOTE_DIR .. '/scratch.md'
local HYPER = { 'cmd', 'alt', 'ctrl', 'shift' }
local WIDTH_RATIO = 0.6
local HEIGHT_RATIO = 0.7

local webview
local hotkey
local previousWindow
-- Last text read from or written to disk; used to skip redundant reloads and writes.
local lastKnownText

local function readNote()
  local file = io.open(NOTE_PATH, 'r')
  if not file then
    return ''
  end
  local text = file:read 'a'
  file:close()
  return text
end

local function writeNote(text)
  if text == lastKnownText then
    return
  end
  if not hs.fs.attributes(NOTE_DIR) then
    hs.fs.mkdir(NOTE_DIR)
  end
  -- Write then rename so a crash mid-write never truncates the note.
  local tmpPath = NOTE_PATH .. '.tmp'
  local file = assert(io.open(tmpPath, 'w'))
  file:write(text)
  file:close()
  os.rename(tmpPath, NOTE_PATH)
  lastKnownText = text
end

local function centeredFrame()
  local screen = hs.screen.mainScreen():frame()
  local w = math.floor(screen.w * WIDTH_RATIO)
  local h = math.floor(screen.h * HEIGHT_RATIO)
  return {
    x = screen.x + math.floor((screen.w - w) / 2),
    y = screen.y + math.floor((screen.h - h) / 2),
    w = w,
    h = h,
  }
end

-- "</" is escaped so note text can never close the inline <script> tag.
local function encodeText(text)
  return (hs.json.encode({ text = text }):gsub('</', '<\\/'))
end

local HTML = [[
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  html, body { margin: 0; height: 100%; background: #1e1e2e; }
  textarea {
    box-sizing: border-box; width: 100%; height: 100%;
    padding: 16px 20px; border: 0; outline: none; resize: none;
    background: #1e1e2e; color: #cdd6f4; caret-color: #f5e0dc;
    font: 14px/1.5 "SF Mono", Menlo, monospace;
  }
</style>
</head>
<body>
<textarea id="note" spellcheck="false" autofocus></textarea>
<script>
  const note = document.getElementById("note");
  const post = (type) =>
    window.webkit.messageHandlers.scratchpad.postMessage({ type, text: note.value });
  let saveTimer;
  note.addEventListener("input", () => {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => post("save"), 500);
  });
  note.addEventListener("keydown", (event) => {
    if (event.key === "Escape") {
      event.preventDefault();
      clearTimeout(saveTimer);
      post("hide");
    }
  });
  window.setNote = (payload) => { note.value = payload.text; };
  window.setNote(__INITIAL__);
</script>
</body>
</html>
]]

local function hide()
  webview:hide()
  if previousWindow then
    previousWindow:focus()
    previousWindow = nil
  end
end

local function onMessage(message)
  local body = message.body
  if type(body) ~= 'table' or type(body.text) ~= 'string' then
    return
  end
  writeNote(body.text)
  if body.type == 'hide' then
    hide()
  end
end

local function create()
  lastKnownText = readNote()
  local controller = hs.webview.usercontent.new('scratchpad'):setCallback(onMessage)
  local html = HTML:gsub('__INITIAL__', function()
    return encodeText(lastKnownText)
  end)
  webview = hs.webview
    .new(centeredFrame(), {}, controller)
    :windowTitle('Scratchpad')
    :windowStyle({ 'titled', 'resizable' })
    :level(hs.drawing.windowLevels.floating)
    :allowTextEntry(true)
    :shadow(true)
    :html(html)
end

local function show()
  previousWindow = hs.window.focusedWindow()
  if not webview then
    create()
  else
    local text = readNote()
    if text ~= lastKnownText then
      lastKnownText = text
      webview:evaluateJavaScript('window.setNote(' .. encodeText(text) .. ')')
    end
    webview:frame(centeredFrame())
  end
  webview:show()
  webview:hswindow():focus()
  webview:evaluateJavaScript 'document.getElementById(\'note\').focus()'
end

function M.toggle()
  if webview and webview:isVisible() then
    -- Flush text typed since the last debounced save before hiding.
    webview:evaluateJavaScript('document.getElementById(\'note\').value', function(result)
      if type(result) == 'string' then
        writeNote(result)
      end
    end)
    hide()
  else
    show()
  end
end

function M.start()
  hotkey = hs.hotkey.bind(HYPER, 's', M.toggle)
end

return M

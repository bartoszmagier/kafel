/// A made-up config with the shapes of a real, hand-kept one: 29 window rules that become 27 app rows
/// (24 editable main rules, 3 read-only ones, one exception) and one Other rule
let windowRulesFixture = #"""
# Test fixture for the settings window. Made up, not copied from anyone's config.
persistent-workspaces = ['1', '2', '3', '4', '5', 'W', 'E', 'C', 'S', 'H']

[mode.main.binding]
alt-1 = 'workspace 1'
alt-shift-1 = 'move-node-to-workspace 1'
alt-g = 'workspace G'
alt-shift-x = '''exec-and-forget cat <<EOF
[[on-window-detected]]
if.app-id = 'com.example.trap'
run = 'layout floating'
EOF'''

[workspace-to-monitor-force-assignment]
Z = 'secondary'

[[on-window-detected]]
if.app-id = 'com.example.editor'
run = "move-node-to-workspace E"

[[on-window-detected]]
if.app-id = 'com.example.lighteditor'
run = 'move-node-to-workspace E'

# The terminal gets a workspace of its own
[[on-window-detected]]
if.app-id = "com.example.terminal"
run = "move-node-to-workspace W" # next to the editor

[[on-window-detected]]
if.app-name-regex-substring = 'Cursorish'
run = "move-node-to-workspace E"

[[on-window-detected]]
if = { app-id = 'com.example.chat' }
run = ['move-node-to-workspace C']

[[on-window-detected]]
if.app-id = 'com.example.mail'
run = 'move-node-to-workspace C'

[[on-window-detected]]
if.app-id = 'com.example.messages'
run = """move-node-to-workspace C"""

[[on-window-detected]]
run = 'move-node-to-workspace C'
[on-window-detected.if]
app-id = 'com.example.signal'

# The player's camera window floats small in a corner, on every workspace.
# Its other windows have the same title, so it's matched by its identifier
[[on-window-detected]]
if.app-id = 'com.example.player'
if.window-ax-identifier = '_NS:9'
run = [
    'layout floating',
    'move-node-to-monitor built-in', # the laptop screen
    'place --size 363x363 top-right',
    'sticky on',
]

# The player's other windows float at their own size
[[on-window-detected]]
if.app-id = 'com.example.player'
run = 'layout floating'

[[on-window-detected]]
if.app-id = 'com.example.music'
run = "move-node-to-workspace S"

[[on-window-detected]]
if.app-id = 'com.example.home'
run = "move-node-to-workspace H"

[[on-window-detected]]
if.app-id = 'com.example.lights'
run = "move-node-to-workspace H"

[[on-window-detected]]
if.app-id = 'com.example.browser'
run = "move-node-to-workspace 5"

[[on-window-detected]]
if.app-id = 'com.example.browser.testing'
run = "move-node-to-workspace 5"

[[on-window-detected]]
if.app-id = 'com.example.calculator'
run = '''
layout floating'''

[[on-window-detected]]
if.app-id = 'com.example.vpn'
# Its window is small anyway
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.cleaner'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.radio'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.store'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.screenshots'
run = "layout floating" # it's a menu bar app

[[on-window-detected]]
if.app-id = 'com.example.tunnel'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.camera-viewer'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.camera-alerts'
run = "layout floating"

[[on-window-detected]]
if.app-id = 'com.example.notes'
run = 'move-node-to-workspace 1'

[[on-window-detected]]
if.app-id = 'com.example.files'
run = 'place 20%,15%,60%,70%'

[[on-window-detected]]
if.app-id = 'com.example.viewer'
run = 'move-node-to-monitor Example-Display-27'

[[on-window-detected]]
if.app-id = 'com.example.meetings'
run = 'move-node-to-monitor Example-Display-27'

[[on-window-detected]]
if.app-id = 'com.example.vm'
run = 'move-node-to-workspace 2'

"""#

let windowRulesFixtureCrLf = windowRulesFixture.replacingOccurrences(of: "\n", with: "\r\n")
let windowRulesFixtureWithoutFinalNewline = String(windowRulesFixture.dropLast())

extends Node
## Reports achievement events, leaderboard scores and the "Now Playing" line
## to RecompLauncher (Recomp Achievements, "events" source).
##
## RecompLauncher starts the game with RL_SESSION set to the name of a named
## pipe; both sides send one JSON object per line, "t" naming the message.
## Started any other way, every call here does nothing.
##
## Game code only makes one-line calls into this file (castle_cleared,
## flagpole_reached, ...); the rules for which achievement each one earns live
## here, next to the event names the achievement list uses.

const SDK_VERSION := 1
const GAME_ID := "super-mario-bros-remastered-public"

## Leaderboard numbers from the achievement list.
const BOARD_ANY_PERCENT := 1
const BOARD_HIGH_SCORE := 2

const CAMPAIGN_NAMES := {
	"SMB1": "Super Mario Bros.",
	"SMBLL": "The Lost Levels",
	"SMBS": "Super Mario Bros. Special",
	"SMBANN": "All Night Nippon",
}

var _pipe: FileAccess = null
var _frame := 0
var _inbox := PackedByteArray()
var _sent_events := {}
var _last_presence := ""
var _casual_sent := false

## A run that started at 1-1 this session and hasn't used a warp pipe.
var _clean_run := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var session := OS.get_environment("RL_SESSION")
	if session.is_empty() or not OS.has_feature("windows"):
		return
	session = session.trim_prefix("\\\\.\\pipe\\")
	# Godot's pipe:// backend opens \\.\pipe\LOCAL\<name>; Windows collapses the
	# "..", so this reaches the launcher's \\.\pipe\<name>.
	_pipe = FileAccess.open("pipe://..\\" + session, FileAccess.READ_WRITE)
	if _pipe == null:
		push_warning("RecompAchievements: couldn't open the launcher's pipe (%s)" % error_string(FileAccess.get_open_error()))
		return
	_send({"t": "hello", "sdk": SDK_VERSION, "console": "", "memory": false,
		"game": GAME_ID, "version": _game_version()})
	get_tree().node_added.connect(_on_node_added)

func _process(_delta: float) -> void:
	if _pipe == null:
		return
	_frame += 1
	_pump()
	if Global.debug_mode and not _casual_sent:
		_casual_sent = true
		_send({"t": "casual", "reason": "debug mode"})

func connected() -> bool:
	return _pipe != null

# --- Hooks called from game code -------------------------------------------

## CastleBridge: the player touched the axe. end_of_game is the bridge's
## end_timer flag, set on the final castle.
func castle_cleared(player: Player, end_of_game: bool) -> void:
	if not _in_story():
		return
	var world: int = Global.world_num
	if player != null and player.power_state != null and player.power_state.state_name == "Small":
		_event("small_castle_clear")
	match Global.current_campaign:
		"SMB1":
			if world == 1:
				_event("smb1_clear_world_1")
			elif world >= 2 and world <= 7:
				_event("smb1_clear_world_%d" % world)
			if end_of_game or world == 8:
				_event("smb1_beat_game")
				if _clean_run:
					_event("smb1_beat_no_warps")
				lboard(BOARD_HIGH_SCORE, Global.score)
				if Global.current_game_mode == Global.GameMode.MARATHON:
					lboard(BOARD_ANY_PERCENT, int(round(SpeedrunHandler.timer * 1000.0)))
		"SMBLL":
			if world == 1:
				_event("smbll_clear_world_1")
			if end_of_game and world == 8:
				_event("smbll_beat_game")

## EndFlagpole: flag_level is 0 (bottom) to 4 (top of the pole).
func flagpole_reached(flag_level: int) -> void:
	if not _in_story():
		return
	if flag_level >= 4:
		_event("flagpole_top")
	if Global.current_campaign == "SMB1" and Global.world_num == 1 and Global.level_num == 1:
		_event("smb1_clear_1_1")

## EndCastle: fireworks after the flag.
func fireworks_shown(amount: int) -> void:
	if amount >= 6 and _in_story():
		_event("fireworks_6")

## WarpPipeArea: the player went down a warp zone pipe.
func warp_used() -> void:
	_clean_run = false
	if _in_story():
		_event("warp_zone")

## ShellClass: one kicked shell chained enemies up to a 1-Up.
func shell_chain_1up() -> void:
	if _in_story():
		_event("shell_chain_1up")

## Player: a stomp chain reached a 1-Up (the staircase trick).
func stomp_chain_1up() -> void:
	if _in_story():
		_event("stair_1up")

## Global: the coin counter rolled over 100.
func hundred_coins() -> void:
	if _in_story():
		_event("coins_100")

## ChallengeModeResults: the level's saved red coin bits, this run included.
func challenge_saved(collected_bits: int) -> void:
	if collected_bits & 0b011111 == 0b011111:
		_event("challenge_red_coins")

## BooRaceHandler: the player reached the flag before Boo.
func boo_race_won() -> void:
	_event("boo_race_win")

## LevelEditor: playtesting the level being edited.
func editor_playtest() -> void:
	_event("editor_play_own_level")
	presence("Playtesting a level in the editor")

## CustomLevelMenu: playing one of the saved local levels (not an online one).
func own_level_played() -> void:
	_event("editor_play_own_level")

# --- Messages ---------------------------------------------------------------

func lboard(board_id: int, value: int) -> void:
	_send({"t": "lboard", "id": board_id, "value": value, "frame": _frame})

func presence(text: String) -> void:
	if text == _last_presence:
		return
	_last_presence = text
	_send({"t": "presence", "text": text})

func _event(event_name: String) -> void:
	if _pipe == null or _sent_events.has(event_name):
		return
	_sent_events[event_name] = true
	_send({"t": "event", "name": event_name, "frame": _frame})

func _send(msg: Dictionary) -> void:
	if _pipe == null:
		return
	_pipe.store_string(JSON.stringify(msg) + "\n")
	if _pipe.get_error() != OK:
		_pipe = null # The launcher went away; stop quietly.

## Reads whatever the launcher sent, without blocking.
func _pump() -> void:
	var available := _pipe.get_length() # For a pipe: bytes waiting to be read.
	if available <= 0:
		return
	_inbox.append_array(_pipe.get_buffer(available))
	var newline := _inbox.find(10)
	while newline != -1:
		var line := _inbox.slice(0, newline).get_string_from_utf8()
		_inbox = _inbox.slice(newline + 1)
		_handle(line)
		newline = _inbox.find(10)

func _handle(line: String) -> void:
	var msg = JSON.parse_string(line)
	if not msg is Dictionary:
		return
	match msg.get("t", ""):
		"list":
			# Events lists have no memory rules, memory boards or presence script.
			_send({"t": "list_ok", "rules": 0, "boards": 0, "presence": false})

# --- Game state -------------------------------------------------------------

## The built-in campaigns, played as a story or a full speedrun.
func _in_story() -> bool:
	return _pipe != null \
		and Global.current_game_mode in [Global.GameMode.CAMPAIGN, Global.GameMode.MARATHON] \
		and Global.current_campaign in Global.CAMPAIGNS \
		and not Global.in_custom_campaign()

func _on_node_added(node: Node) -> void:
	if node is Level:
		_level_started.call_deferred()

func _level_started() -> void:
	if _in_story():
		if Global.world_num == 1 and Global.level_num == 1:
			_clean_run = true
		if Global.current_campaign == "SMB1" and Global.second_quest:
			_event("smb1_second_quest")
	presence(_level_presence())

func _level_presence() -> String:
	var where := "World %d-%d" % [Global.world_num, Global.level_num]
	var game: String = CAMPAIGN_NAMES.get(Global.current_campaign, "")
	var mode: int = Global.current_game_mode
	if mode == Global.GameMode.MARATHON:
		return "Speedrunning %s, %s" % [game, where]
	if mode == Global.GameMode.MARATHON_PRACTICE:
		return "Practicing %s %s" % [game, where]
	if mode == Global.GameMode.BOO_RACE:
		return "Racing Boo in %s" % where
	if mode == Global.GameMode.CHALLENGE:
		return "Challenge Mode, %s %s" % [game, where]
	if mode == Global.GameMode.LEVEL_EDITOR:
		return "Building a level"
	if mode == Global.GameMode.CUSTOM_LEVEL:
		return "Playing a custom level"
	if Global.in_custom_campaign():
		return "Playing a custom campaign"
	if game.is_empty():
		return where
	return "%s, %s" % [game, where]

func _game_version() -> String:
	var f := FileAccess.open("res://version.txt", FileAccess.READ)
	return f.get_as_text().strip_edges() if f else ""

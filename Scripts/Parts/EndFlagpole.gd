extends Node2D

const FLAG_POINTS := [100, 400, 800, 2000, 5000]

const FLAG_POINTS_MODERN := [100, 200, 800, 4000, 8000]

signal player_reached

signal sequence_begin

var flag_direction := -1

func on_area_entered(area: Area2D) -> void:
	if area.owner is Player:
		player_touch(area.owner)

func player_touch(player: Player) -> void:
	if ConditionalClear.valid == false:
		return
	player_reached.emit()
	if Global.current_game_mode == Global.GameMode.MARATHON_PRACTICE:
		SpeedrunHandler.is_warp_run = false
		SpeedrunHandler.run_finished()
	Global.can_pause = false
	if get_node_or_null("Top") != null:
		$Top.queue_free()
	$Hitbox.queue_free()
	get_tree().call_group("Enemies", "flag_die")
	give_points(player)
	Global.can_time_tick = false
	if player.can_pose_anim == false:
		player.z_index = -2
	player.global_position.x = global_position.x - 5
	$Animation.play("FlagDown")
	player.state_machine.transition_to("FlagPole")
	if not player.physics_params("FLAG_SKIP_GRAB", player.ENDING_PARAMETERS):
		AudioManager.set_music_override(AudioManager.MUSIC_OVERRIDES.SILENCE, 99, false)
		AudioManager.play_global_sfx("flag_slide")
		if player.physics_params("FLAG_HANG_TIMER", player.ENDING_PARAMETERS) > 0:
			await get_tree().create_timer(player.physics_params("FLAG_HANG_TIMER", player.ENDING_PARAMETERS), false).timeout
	else:
		AudioManager.play_global_sfx("flag_slide")
	sequence_begin.emit()
	if Global.current_game_mode == Global.GameMode.BOO_RACE:
		AudioManager.set_music_override(AudioManager.MUSIC_OVERRIDES.RACE_WIN, 99, false)
	else:
		AudioManager.set_music_override(AudioManager.MUSIC_OVERRIDES.LEVEL_COMPLETE, 99, false)
	Global.level_complete_begin.emit()
	deactivate_all_generators()
	await get_tree().create_timer(1, false).timeout
	if [Global.GameMode.BOO_RACE].has(Global.current_game_mode) == false:
		Global.tally_time()

func deactivate_all_generators() -> void:
	for i in get_tree().get_nodes_in_group("EntityGenerators"):
		i.active = false
		i.deactivate()
	get_tree().call_group("Enemies", "start_retreat") # Lakitus

func _ready() -> void:
	$FlagJoint/Flag.position.x = 8 * flag_direction
	$FlagJoint/Flag.scale.x = -flag_direction

func _physics_process(_delta: float) -> void:
	$Hollow.visible = not ConditionalClear.valid
	$Pole.visible = ConditionalClear.valid
	$FlagJoint.visible = $Pole.visible

func give_points(player: Player) -> void:
	var value = clamp(int(lerp(0, 4, (player.global_position.y / -144))), 0, 4)
	RecompAchievements.flagpole_reached(value)
	var nearest_value = FLAG_POINTS[value]
	if Settings.file.difficulty.flagpole_lives:
		nearest_value = FLAG_POINTS_MODERN[value]
	$Score.text = str(nearest_value)
	if nearest_value == 8000 and not [Global.GameMode.CHALLENGE, Global.GameMode.BOO_RACE].has(Global.current_game_mode) and not Settings.file.difficulty.inf_lives:
		AudioManager.play_sfx("1_up", global_position)
		Global.lives += 1
		$ScoreNoteSpawner.spawn_one_up_note()
	else:
		Global.score += nearest_value
		$Score/Animation2.play("ScoreRise")

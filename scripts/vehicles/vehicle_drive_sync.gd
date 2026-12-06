extends Node

const Vehicle := preload("res://scripts/vehicles/prototype_vehicle.gd")
const COMMAND_INTERVAL := 0.05
const COMMAND_TIMEOUT_MS := 300
const POSE_TIMEOUT_MS := 300
const PLAYBACK_DELAY := 0.10
const SAFE_COMMAND := Vector3(0.0, 1.0, 0.0)

var driver_generation := 0
var _driver := 0
var _vehicle: Vehicle
var _tick := 0
var _pose_epoch := 0
var _elapsed := 0.0
var _sent_steps: Dictionary[int, int] = {}
var _command := SAFE_COMMAND
var _last_command_ms := -1
var _last_command_step := -1
var _last_sequence := 0
var _sequence := 0
var _latest_step := -1
var _playback_step := 0.0
var _latest_pose_ms := 0
var _poses: Array[Transform3D] = []
var _pose_steps: Array[int] = []


func setup(vehicle: Vehicle) -> void:
	_vehicle = vehicle


## Display-only speed. Use the simulator on the host and timestamped host poses on clients.
func dashboard_speed_mps() -> float:
	if multiplayer.is_server():
		var velocity := _vehicle.linear_velocity
		return Vector2(velocity.x, velocity.z).length()
	if _poses.size() < 2 or Time.get_ticks_msec() - _latest_pose_ms > POSE_TIMEOUT_MS:
		return 0.0
	var latest := _poses.size() - 1
	var travel := _poses[latest].origin - _poses[latest - 1].origin
	var ticks := _pose_steps[latest] - _pose_steps[latest - 1]
	return Vector2(travel.x, travel.z).length() * Engine.physics_ticks_per_second / ticks


func reset_session() -> void:
	driver_generation = 0
	_driver = 0
	_tick = 0
	_pose_epoch = 0
	_elapsed = 0.0
	_sent_steps.clear()
	_clear_command()
	_latest_step = -1
	_playback_step = 0.0
	_poses.clear()
	_pose_steps.clear()


func update_driver(peer_id: int) -> void:
	if peer_id != _driver:
		_driver = peer_id
		driver_generation += 1
		_clear_command()
		_apply(SAFE_COMMAND)


func receive_driver(peer_id: int, generation: int) -> void:
	if generation != driver_generation:
		_sequence = 0
	driver_generation = generation
	_driver = peer_id


func host_step(delta: float, input_allowed: bool, recovering: bool) -> void:
	_tick += 1
	var now := Time.get_ticks_msec()
	var command := SAFE_COMMAND
	if not recovering and _driver == 1 and input_allowed:
		command = _read_input()
	elif not recovering and _driver > 1 and _last_command_ms >= 0 and now - _last_command_ms <= COMMAND_TIMEOUT_MS:
		command = _command
	_apply(command)
	if _period_elapsed(delta) and not multiplayer.get_peers().is_empty():
		_remember_step(now)
		_receive_pose.rpc(_pose_epoch, _tick, _vehicle.global_transform)


func client_step(delta: float, input_allowed: bool) -> void:
	_interpolate(delta)
	if not _period_elapsed(delta) or _driver != multiplayer.get_unique_id() or _latest_step < 0:
		return
	_sequence += 1
	var command := _read_input() if input_allowed else SAFE_COMMAND
	_submit_drive.rpc_id(1, driver_generation, _sequence, _latest_step, command)


func send_initial_pose(peer_id: int) -> void:
	_remember_step(Time.get_ticks_msec())
	_receive_initial_pose.rpc_id(peer_id, _pose_epoch, _tick, _vehicle.global_transform)


func teleport(pose: Transform3D) -> void:
	driver_generation += 1
	_clear_command()
	_vehicle.linear_velocity = Vector3.ZERO
	_vehicle.angular_velocity = Vector3.ZERO
	_vehicle.global_transform = pose
	_apply(SAFE_COMMAND)
	_vehicle.reset_physics_interpolation()
	_pose_epoch += 1
	_sent_steps.clear()
	if not multiplayer.get_peers().is_empty():
		_remember_step(Time.get_ticks_msec())
		_receive_initial_pose.rpc(_pose_epoch, _tick, pose)


func _period_elapsed(delta: float) -> bool:
	_elapsed += delta
	if _elapsed + 0.000001 < COMMAND_INTERVAL:
		return false
	_elapsed = maxf(0.0, _elapsed - COMMAND_INTERVAL)
	return true


func _read_input() -> Vector3:
	return Vector3(
		Input.get_axis("move_backward", "move_forward"),
		Input.get_action_strength("jump"),
		Input.get_axis("move_left", "move_right"),
	)


func _apply(command: Vector3) -> void:
	_vehicle.set_drive_command(command.x, command.y, command.z)


func _clear_command() -> void:
	_command = SAFE_COMMAND
	_last_command_ms = -1
	_last_command_step = -1
	_last_sequence = 0
	_sequence = 0


func _remember_step(now: int) -> void:
	for step in _sent_steps.keys():
		if now - _sent_steps[step] > COMMAND_TIMEOUT_MS:
			_sent_steps.erase(step)
	if not _sent_steps.has(_tick):
		_sent_steps[_tick] = now


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _submit_drive(generation: int, sequence: int, step: int, command: Vector3) -> void:
	var sender := multiplayer.get_remote_sender_id()
	var now := Time.get_ticks_msec()
	if (
		not multiplayer.is_server()
		or sender <= 1
		or sender != _driver
		or generation != driver_generation
		or sequence <= _last_sequence
		or step < _last_command_step
		or not _sent_steps.has(step)
		or now - _sent_steps[step] > COMMAND_TIMEOUT_MS
		or not command.is_finite()
		or absf(command.x) > 1.0
		or command.y < 0.0
		or command.y > 1.0
		or absf(command.z) > 1.0
	):
		return
	_command = command
	_last_command_ms = now
	_last_command_step = step
	_last_sequence = sequence


@rpc("authority", "reliable")
func _receive_initial_pose(epoch: int, step: int, pose: Transform3D) -> void:
	if epoch < _pose_epoch or (epoch == _pose_epoch and step <= _latest_step):
		return
	_pose_epoch = epoch
	_latest_step = step
	_playback_step = step
	_pose_steps.assign([step])
	_poses.assign([pose])
	_vehicle.freeze = true
	_vehicle.global_transform = pose
	_vehicle.reset_physics_interpolation()


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _receive_pose(epoch: int, step: int, pose: Transform3D) -> void:
	if _latest_step < 0 or epoch != _pose_epoch or step <= _latest_step:
		return
	_latest_step = step
	_latest_pose_ms = Time.get_ticks_msec()
	_pose_steps.append(step)
	_poses.append(pose)
	if _poses.size() > 10:
		_pose_steps.pop_front()
		_poses.pop_front()


func _interpolate(delta: float) -> void:
	if _poses.size() < 2:
		return
	var ticks_per_second := float(Engine.physics_ticks_per_second)
	var desired := _latest_step - PLAYBACK_DELAY * ticks_per_second
	_playback_step = maxf(_playback_step, desired - ticks_per_second * COMMAND_INTERVAL)
	# Converge gently toward the delayed timeline, without extrapolating missing poses.
	var correction := clampf((desired - _playback_step) * 0.15, -0.2, 0.2)
	_playback_step = minf(_playback_step + delta * ticks_per_second + correction, _latest_step)
	while _pose_steps.size() > 2 and _pose_steps[1] <= _playback_step:
		_pose_steps.pop_front()
		_poses.pop_front()
	var weight := clampf(inverse_lerp(_pose_steps[0], _pose_steps[1], _playback_step), 0.0, 1.0)
	_vehicle.global_transform = _poses[0].interpolate_with(_poses[1], weight)

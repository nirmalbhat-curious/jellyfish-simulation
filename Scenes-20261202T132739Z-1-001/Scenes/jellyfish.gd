extends CharacterBody2D

@export var base_speed: float = 250.0
@export var pulse_frequency: float = 1.3
@export var drag: float = 2.5
@export var is_coordinated: bool = true
@export_enum("Random Walk", "Lawn Mower", "Frontier-Based", "Voronoi-Based")
var search_algorithm: int = 3
@export var seperation_dist: float = 220.0
@export var sensor_range: float = 350.0
@export var turn_speed: float = 4.0

@onready var anim_player: AnimationPlayer = $Sprite2D/AnimationPlayer
@onready var jellyfish: Sprite2D = $Sprite2D
@onready var sensor: Area2D = $PollutionSensor

var internal_timer: float = 0.0
var heading_direction: Vector2 = Vector2.RIGHT
var lawn_direction: float = 1.0
var lawn_row_spacing: float = 120.0
var lawn_target_y: float = -1.0
var lawn_turning: bool = false
var frontier_target: Vector2 = Vector2.ZERO
var frontier_path: PackedVector2Array = PackedVector2Array()
var path_index: int = 0
var voronoi_target: Vector2 = Vector2.ZERO
var voronoi_path: PackedVector2Array = PackedVector2Array()
var voronoi_path_index: int = 0
var current_speed: float = 0.0
var is_contracting: bool = false

func _ready() -> void:
    collision_layer = 2
    collision_mask = 1
    var team_color = Color.LIGHT_PINK if is_coordinated else Color.TURQUOISE
    jellyfish.modulate = team_color
    add_to_group("jellyfish_swarm")
    sensor.area_entered.connect(_on_sensor_area_entered)
    
    if OS.has_feature("random_mode"):
        get_window().title = "WINDOW 1: RANDOM WALKERS"
        is_coordinated = false
    elif OS.has_feature("swarm_mode"):
        get_window().title = "WINDOW 2: COORDINATED SWARM"
        is_coordinated = true
        
    internal_timer = randf_range(0.0, 2.0)
    var random_angle = randf_range(0, 2 * PI)
    heading_direction = Vector2.from_angle(random_angle)
    jellyfish.rotation = heading_direction.angle() + PI/2
    jellyfish.modulate = Color.LIGHT_PINK if is_coordinated else Color.TURQUOISE

func _physics_process(delta: float) -> void:
    var wave_value = sin(internal_timer * pulse_frequency * 2 * PI)
    internal_timer += delta
    
    if wave_value > 0.7 and not is_contracting:
        is_contracting = true
        current_speed = base_speed
        anim_player.play("pulse", -1, 0.7)
        var random_drift = Vector2(randf_range(-0.15, 0.15), randf_range(-0.15, 0.15))
        heading_direction = (heading_direction + random_drift).normalized()
    elif wave_value <= 0.7:
        is_contracting = false
        
    if not is_contracting:
        current_speed = lerp(current_speed, 0.0, drag * delta)
    
    if search_algorithm == 0:
    # Random Walk: no swarm coordination
        pass

    elif search_algorithm == 1:
        var lawn_force = get_lawn_mower_direction()
        heading_direction = heading_direction.lerp(
            lawn_force,
            turn_speed * delta
        ).normalized()

    elif search_algorithm == 2:
        var frontier_force = get_frontier_direction()

        if frontier_force != Vector2.ZERO:
            heading_direction = frontier_force

    elif search_algorithm == 3:
        var voronoi_force = get_voronoi_direction()

        if voronoi_force != Vector2.ZERO:
            heading_direction = voronoi_force

    velocity = heading_direction * current_speed
    if velocity.length() > 5.0:
        var target_angle = heading_direction.angle() + PI/2
        jellyfish.rotation = lerp_angle(jellyfish.rotation, target_angle, 5.0 * delta)
        
    var collision = move_and_collide(velocity * delta)
    if collision:
        heading_direction = heading_direction.bounce(collision.get_normal()).normalized()


func get_swarm_steering() -> Vector2:
    var seperation: Vector2 = Vector2.ZERO
    var cohesion: Vector2 = Vector2.ZERO
    var neighbour_count: int = 0

    for peer in get_tree().get_nodes_in_group("jellyfish_swarm"):
        if peer == self or peer.is_coordinated != is_coordinated:
            continue

        var dist = global_position.distance_to(peer.global_position)

        if dist < sensor_range:
            neighbour_count += 1
            cohesion += peer.global_position

            if dist < seperation_dist and dist > 0:
                var push = (global_position - peer.global_position).normalized()
                seperation += push * ((seperation_dist - dist) / seperation_dist)

    if neighbour_count > 0:
        var centre_of_mass = cohesion / neighbour_count
        cohesion = (centre_of_mass - global_position).normalized()

    var explore_pull := Vector2.ZERO
    var sim = get_tree().get_first_node_in_group("simulation_manager")

    if sim and sim.has_method("get_unmapped_water_direction"):
        explore_pull = sim.get_unmapped_water_direction(global_position)

    var hotspot_pull := Vector2.ZERO

    for spot in get_tree().get_nodes_in_group("pollution_hotspots"):
        if not spot.get_meta("found", false):
            var dist = global_position.distance_to(spot.global_position)

            if dist < 280.0:
                hotspot_pull += (spot.global_position - global_position).normalized()

    return (seperation * 3.0) + (cohesion * 0.15) + (explore_pull * 2.5) + (hotspot_pull * 4.0)

func _on_sensor_area_entered(area: Area2D) -> void:
    if area.is_in_group("pollution_hotspots") and not area.get_meta("found", false):
        area.set_meta("found", true)
        
        var rect = area.get_node_or_null("ColorRect")
        if rect:
            rect.color = Color.html("#4ade80")
            rect.color.a = 0.6
            
        get_tree().call_group("simulation_manager", "register_hotspot_found")

func get_lawn_mower_direction() -> Vector2:
    var sim = get_tree().get_first_node_in_group("simulation_manager")

    if sim == null:
        return heading_direction

    var left_bound = 80.0
    var right_bound = float(sim.MAP_WIDTH * sim.TILE_SIZE - 80)
    var bottom_bound = float(sim.MAP_HEIGHT * sim.TILE_SIZE - 80)

    if lawn_target_y < 0:
        lawn_target_y = global_position.y

    # Check whether a horizontal sweep has reached an edge
    if not lawn_turning:
        if lawn_direction > 0 and global_position.x >= right_bound:
            lawn_direction = -1.0
            lawn_target_y = min(lawn_target_y + lawn_row_spacing, bottom_bound)
            lawn_turning = true

        elif lawn_direction < 0 and global_position.x <= left_bound:
            lawn_direction = 1.0
            lawn_target_y = min(lawn_target_y + lawn_row_spacing, bottom_bound)
            lawn_turning = true

    # Finish the vertical transition
    if lawn_turning and abs(global_position.y - lawn_target_y) < 15:
        lawn_turning = false

    var vertical_direction = 0.0

    if lawn_turning:
        vertical_direction = sign(lawn_target_y - global_position.y)

    return Vector2(lawn_direction, vertical_direction * 1.5).normalized()

func get_frontier_direction() -> Vector2:
    var sim = get_tree().get_first_node_in_group("simulation_manager")

    if sim == null:
        return Vector2.ZERO

    # Select a frontier if we don't have a target
    if frontier_target == Vector2.ZERO:
        frontier_target = sim.get_nearest_frontier(global_position, self)

        if frontier_target == Vector2.ZERO:
            return Vector2.ZERO

        sim.claim_frontier(self, frontier_target)

        # Calculate an A* path to the selected frontier
        frontier_path = sim.get_astar_path(
            global_position,
            frontier_target
        )

        # If no path exists, discard this target
        if frontier_path.is_empty():
            sim.release_frontier(self)
            frontier_target = Vector2.ZERO
            return Vector2.ZERO

        # Skip the starting position
        path_index = 1 if frontier_path.size() > 1 else 0

    # Check whether the path is complete
    if path_index >= frontier_path.size():
        sim.release_frontier(self)
        frontier_target = Vector2.ZERO
        frontier_path = PackedVector2Array()
        path_index = 0
        return Vector2.ZERO

    # Get the next waypoint
    var waypoint = frontier_path[path_index]

    # Move to the next waypoint when close enough
    if global_position.distance_to(waypoint) < sim.TILE_SIZE * 0.35:
        path_index += 1

        if path_index >= frontier_path.size():
            sim.release_frontier(self)
            frontier_target = Vector2.ZERO
            frontier_path = PackedVector2Array()
            path_index = 0
            return Vector2.ZERO

        waypoint = frontier_path[path_index]

    return (waypoint - global_position).normalized()

func get_voronoi_direction() -> Vector2:
    var sim = get_tree().get_first_node_in_group("simulation_manager")

    if sim == null:
        return Vector2.ZERO

    # Select a target if we don't have one
    if voronoi_target == Vector2.ZERO:

        # Reassign if the current territory is sufficiently explored
        var coverage = sim.get_territory_coverage(get_instance_id())

        if coverage >= 85.0:
            var reassigned = sim.reassign_voronoi_territory(self)

            if not reassigned:
                    return Vector2.ZERO

        voronoi_target = sim.get_voronoi_target(self)

        if voronoi_target == Vector2.ZERO:
            return Vector2.ZERO


        # Calculate an A* path
        voronoi_path = sim.get_astar_path(
            global_position,
            voronoi_target
        )

        if voronoi_path.is_empty():
            voronoi_target = Vector2.ZERO
            return Vector2.ZERO

        voronoi_path_index = 1 if voronoi_path.size() > 1 else 0

    # Check whether the path is complete
    if voronoi_path_index >= voronoi_path.size():
        voronoi_target = Vector2.ZERO
        voronoi_path = PackedVector2Array()
        voronoi_path_index = 0
        return Vector2.ZERO

    # Get the next waypoint
    var waypoint = voronoi_path[voronoi_path_index]

    # Move to the next waypoint when close enough
    if global_position.distance_to(waypoint) < sim.TILE_SIZE * 0.35:
        voronoi_path_index += 1

        if voronoi_path_index >= voronoi_path.size():
            voronoi_target = Vector2.ZERO
            voronoi_path = PackedVector2Array()
            voronoi_path_index = 0
            return Vector2.ZERO

        waypoint = voronoi_path[voronoi_path_index]

    return (waypoint - global_position).normalized()
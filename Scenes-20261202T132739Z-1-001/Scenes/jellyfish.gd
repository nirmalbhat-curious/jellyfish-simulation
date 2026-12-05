extends CharacterBody2D

@export var base_speed: float = 250.0
@export var pulse_frequency: float = 1.3
@export var drag: float = 2.5
@export var is_coordinated: bool = true
@export_enum("Random Walk", "Lawn Mower", "Frontier-Based", "Voronoi-Based")
var search_algorithm: int = 0
@export var seperation_dist: float = 220.0
@export var sensor_range: float = 350.0
@export var turn_speed: float = 4.0

@onready var anim_player: AnimationPlayer = $Sprite2D/AnimationPlayer
@onready var jellyfish: Sprite2D = $Sprite2D
@onready var sensor: Area2D = $PollutionSensor

var internal_timer: float = 0.0
var heading_direction: Vector2 = Vector2.RIGHT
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
        # Lawn Mower (we will implement this later)
        pass

    elif search_algorithm == 2:
        # Frontier-Based
        var explore_force = get_swarm_steering()
        if explore_force != Vector2.ZERO:
            heading_direction = heading_direction.lerp(
                explore_force.normalized(),
                turn_speed * delta
            ).normalized()

    elif search_algorithm == 3:
        # Voronoi-Based (we will implement this later)
        pass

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

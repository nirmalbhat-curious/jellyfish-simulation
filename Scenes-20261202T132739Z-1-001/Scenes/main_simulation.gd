extends Node2D

#Fucking thing lags at 99 percent and i dont know how to fix it.

@onready var tile_map: TileMapLayer = $BaseTileMap
@onready var score_label: Label = $CanvasLayer/ScoreLabel
@export_range(35,65) var rock_density: int = 47
@export_range(1, 30) var total_hotspots: int = 8
@export_range(1, 50) var jellyfish_count: int = 5
@export var jellyfish_scene: PackedScene = preload("res://Scenes-20261202T132739Z-1-001/Scenes/jellyfish.tscn")
@export var target_map_percent: float = 95.0


const MAP_WIDTH: int = 100
const MAP_HEIGHT: int = 100
const TILE_SIZE: int = 16
const WALL_TILE_ID: int = 0 

var cave_grid: Array = []  # 0 --> Unmapped Water, 1 --> Rock Wall, 2 --> Mapped Water 
var total_water_cells: int = 0
var mapped_water_cells: int = 0
var found_hotspots: int = 0
var elapsed_time: float = 0.0
var hotspot_benchmark_time: float = -1.0
var map_95_benchmark_time: float = -1.0
var task_complete: bool = false
var current_seed: int = 0
var log_timer: float = 0.0
var time_series_rows: Array[String] = []
var frontier_claims: Dictionary = {}
var voronoi_seed_positions: Dictionary = {}
var voronoi_territory_cells: Dictionary = {}

func _ready() -> void:
    current_seed = int(Time.get_unix_time_from_system() / 5.0)
    add_to_group("simulation_manager")
    seed(current_seed)
    print("Simulation Cave Seed: ", current_seed)

    generate_cave()
    spawn_jellyfish()
    place_jelly_in_open_water()

    # Store initial positions for Voronoi territories
    voronoi_seed_positions.clear()

    for jelly in get_tree().get_nodes_in_group("jellyfish_swarm"):
        voronoi_seed_positions[jelly.get_instance_id()] = jelly.global_position

    generate_voronoi_territories()

    spawn_pollution_hotspots(total_hotspots)
    

func _process(delta: float) -> void:
    if task_complete:
        return
    
    elapsed_time += delta
    log_timer += delta
    track_cave_mapping()
    
    var map_percent = (float(mapped_water_cells) / max(total_water_cells, 1)) * 100.0
    
    if log_timer >= 1.0:
        log_timer = 0.0
        var mode_name = "Random" if OS.has_feature("random_mode") else "Coordinated"
        time_series_rows.append("%d,%s,%.1f,%.2f,%d" % [current_seed, mode_name, elapsed_time, map_percent, found_hotspots])
    
    if map_percent >= target_map_percent and hotspot_benchmark_time >= 0.0 and map_95_benchmark_time < 0.0:
        map_95_benchmark_time = elapsed_time
        export_csv_data(map_percent)
        
    if map_percent >= 100.0 and hotspot_benchmark_time >= 0.0:
        task_complete = true
        score_label.text = "100%% COMPLETE! Hotspots: %.1fs | 95%% Map: %.1fs | 100%% Map: %.1fs" % [hotspot_benchmark_time, map_95_benchmark_time, elapsed_time]
        score_label.modulate = Color.html("#4ade80")
        return
        
    var hotspot_status = "%.1fs (4/4)" % hotspot_benchmark_time if hotspot_benchmark_time >= 0.0 else "%d/%d" % [found_hotspots, total_hotspots]
    var map_95_status = " [95%%: %.1fs]" % map_95_benchmark_time if map_95_benchmark_time >= 0.0 else ""
    score_label.text = "Time: %.1fs | Cave Mapped: %.1f%%%s | Hotspots: %s" % [elapsed_time, map_percent, map_95_status, hotspot_status]

func generate_cave():
    cave_grid.clear()
    for x in range(MAP_WIDTH):
        cave_grid.append([])
        for y in range(MAP_HEIGHT):
            if x == 0 or x == MAP_WIDTH - 1 or y == 0 or y == MAP_HEIGHT - 1:
                cave_grid[x].append(1)
            else:
                cave_grid[x].append(1 if randi() % 100 < rock_density else 0)
                
    for step in range(3):
        var next_grid = []
        for x in range(MAP_WIDTH):
            next_grid.append(cave_grid[x].duplicate())
        for x in range(1, MAP_WIDTH - 1):
            for y in range(1, MAP_HEIGHT - 1):
                var walls = count_wall_neighbours(x, y)
                next_grid[x][y] = 1 if walls > 4 else 0 
        cave_grid = next_grid
        
    keep_only_largest_cavern()
        
    tile_map.clear()
    total_water_cells = 0
    for x in range(MAP_WIDTH):
        for y in range(MAP_HEIGHT):
            if cave_grid[x][y] == 1:
                tile_map.set_cell(Vector2i(x, y), WALL_TILE_ID, Vector2i(0, 0))
            else:
                total_water_cells += 1

func keep_only_largest_cavern() -> void:
    var visited = {}
    var all_caverns: Array = []
    
    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):
            var pos = Vector2i(x, y)
            if cave_grid[x][y] == 0 and not visited.has(pos):
                all_caverns.append(flood_fill_cavern(pos, visited))
                
    if all_caverns.is_empty():
        return
        
    var largest_cavern: Array = all_caverns[0]
    for cavern in all_caverns:
        if cavern.size() > largest_cavern.size():
            largest_cavern = cavern
            
    var main_tiles = {}
    for tile in largest_cavern:
        main_tiles[tile] = true
        
    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):
            if not main_tiles.has(Vector2i(x, y)):
                cave_grid[x][y] = 1

func flood_fill_cavern(start: Vector2i, visited: Dictionary) -> Array:
    var queue: Array[Vector2i] = [start]
    var cavern_tiles: Array[Vector2i] = []
    visited[start] = true
    
    while queue.size() > 0:
        var current = queue.pop_front()
        cavern_tiles.append(current)
        
        for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
            var next = current + dir
            if next.x > 0 and next.x < MAP_WIDTH - 1 and next.y > 0 and next.y < MAP_HEIGHT - 1:
                if cave_grid[next.x][next.y] == 0 and not visited.has(next):
                    visited[next] = true
                    queue.append(next)
                    
    return cavern_tiles
                
func count_wall_neighbours(gx: int, gy: int) -> int:
    var count = 0
    for x in range(gx - 1, gx + 2):
        for y in range(gy - 1, gy + 2):
            if x == gx and y == gy:
                continue
            if cave_grid[x][y] == 1:
                count += 1
    return count

func spawn_jellyfish() -> void:
    var entities = $Entities

    # Remove existing jellyfish
    for jelly in entities.get_children():
        jelly.free()

    # Spawn the requested number
    for i in range(jellyfish_count):
        var jelly = jellyfish_scene.instantiate()
        entities.add_child(jelly)

    print("Jellyfish spawned: ", get_tree().get_nodes_in_group("jellyfish_swarm").size())

func place_jelly_in_open_water() -> void:
    for jelly in get_tree().get_nodes_in_group("jellyfish_swarm"):
        while true:
            var rx = randi_range(3, MAP_WIDTH - 4)
            var ry = randi_range(3, MAP_HEIGHT - 4)
            if cave_grid[rx][ry] == 0:
                jelly.global_position = Vector2(rx * TILE_SIZE + 8, ry * TILE_SIZE + 8)
                break

func track_cave_mapping() -> void:
    for jelly in get_tree().get_nodes_in_group("jellyfish_swarm"):
        var gx = int(jelly.global_position.x / TILE_SIZE)
        var gy = int(jelly.global_position.y / TILE_SIZE)
        
        for x in range(gx - 1, gx + 2):
            for y in range(gy - 1, gy + 2):
                if x > 0 and x < MAP_WIDTH - 1 and y > 0 and y < MAP_HEIGHT - 1:
                    if cave_grid[x][y] == 0:
                        cave_grid[x][y] = 2
                        mapped_water_cells += 1
                        
                        var trail = ColorRect.new()
                        trail.size = Vector2(14, 14)
                        trail.position = Vector2(x * TILE_SIZE + 1, y * TILE_SIZE + 1)
                        trail.color = Color(0.2, 0.6, 1.0, 0.08)
                        trail.z_index = -1
                        add_child(trail)

func get_unmapped_water_direction(world_pos: Vector2) -> Vector2:
    var gx = int(world_pos.x / TILE_SIZE)
    var gy = int(world_pos.y / TILE_SIZE)
    
    for radius in range(2, 22, 2):
        var best_dir := Vector2.ZERO
        var found_unmapped := false
        
        for dx in range(-radius, radius + 1, 2):
            for dy in range(-radius, radius + 1, 2):
                if abs(dx) != radius and abs(dy) != radius:
                    continue
                var nx = gx + dx
                var ny = gy + dy
                if nx > 0 and nx < MAP_WIDTH - 1 and ny > 0 and ny < MAP_HEIGHT - 1:
                    if cave_grid[nx][ny] == 0:
                        best_dir += Vector2(dx, dy).normalized()
                        found_unmapped = true
                        
        if found_unmapped:
            return best_dir.normalized()
            
    return Vector2.ZERO

func spawn_pollution_hotspots(count: int) -> void:
    var placed = 0
    while placed < count:
        var rx = randi_range(4, MAP_WIDTH - 5)
        var ry = randi_range(4, MAP_HEIGHT - 5)
        if cave_grid[rx][ry] == 0:
            var hotspot = Area2D.new()
            hotspot.global_position = Vector2(rx * TILE_SIZE + 8, ry * TILE_SIZE + 8)
            hotspot.add_to_group("pollution_hotspots")
            
            var col = CollisionShape2D.new()
            var shape = RectangleShape2D.new()
            shape.size = Vector2(36, 36)
            col.shape = shape
            hotspot.add_child(col)
            
            var rect = ColorRect.new()
            rect.name = "ColorRect"
            rect.size = Vector2(36, 36)
            rect.position = Vector2(-18, -18)
            rect.color = Color(0.95, 0.2, 0.2, 0.5)
            hotspot.add_child(rect)
            
            add_child(hotspot)
            placed += 1

func register_hotspot_found() -> void:
    if hotspot_benchmark_time >= 0.0:
        return
    found_hotspots += 1
    if found_hotspots >= total_hotspots:
        hotspot_benchmark_time = elapsed_time
        print("Hotspot Benchmark Time: %.2fs" % hotspot_benchmark_time)

func export_csv_data(final_map_percent: float) -> void:
    var is_random = OS.has_feature("random_mode")
    var mode_name = "Random" if is_random else "Coordinated"
    var prefix = "random" if is_random else "swarm"
    
    var summary_path = "user://%s_summary.csv" % prefix
    var write_summary_header = not FileAccess.file_exists(summary_path)
    var summary_file = FileAccess.open(summary_path, FileAccess.READ_WRITE if not write_summary_header else FileAccess.WRITE)
    if summary_file:
        if write_summary_header:
            summary_file.store_line("Seed,Strategy,Hotspot_Time_Sec,Cave_Mapped_Time_Sec,Final_Map_Percent")
        else:
            summary_file.seek_end()
        summary_file.store_line("%d,%s,%.2f,%.2f,%.1f" % [current_seed, mode_name, hotspot_benchmark_time, map_95_benchmark_time, final_map_percent])
        summary_file.close()
        
    var timeseries_path = "user://%s_timeseries.csv" % prefix
    var write_ts_header = not FileAccess.file_exists(timeseries_path)
    var ts_file = FileAccess.open(timeseries_path, FileAccess.READ_WRITE if not write_ts_header else FileAccess.WRITE)
    if ts_file:
        if write_ts_header:
            ts_file.store_line("Seed,Strategy,Time_Sec,Cave_Mapped_Percent,Hotspots_Found")
        else:
            ts_file.seek_end()
        for row in time_series_rows:
            ts_file.store_line(row)
        ts_file.close()
        
    print("Saved CSV files to: ", ProjectSettings.globalize_path("user://"))

func get_frontier_cells() -> Array:
    var frontiers: Array = []

    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):

            # Look for unexplored water
            if cave_grid[x][y] != 0:
                continue

            # Check its four neighbouring cells
            var has_mapped_neighbour = false

            var directions = [
                Vector2i(1, 0),
                Vector2i(-1, 0),
                Vector2i(0, 1),
                Vector2i(0, -1)
            ]

            for dir in directions:
                var nx = x + dir.x
                var ny = y + dir.y

                if cave_grid[nx][ny] == 2:
                    has_mapped_neighbour = true
                    break

            if has_mapped_neighbour:
                frontiers.append(Vector2(x * TILE_SIZE, y * TILE_SIZE))

    return frontiers

func get_nearest_frontier(world_pos: Vector2, requester: Node2D = null) -> Vector2:
    var visited = {}
    var best_frontier = Vector2.ZERO
    var best_score = -INF

    var directions = [
        Vector2i(1, 0),
        Vector2i(-1, 0),
        Vector2i(0, 1),
        Vector2i(0, -1)
    ]

    # Find connected unexplored regions
    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):

            var start = Vector2i(x, y)

            if cave_grid[x][y] != 0 or visited.has(start):
                continue

            var queue: Array[Vector2i] = [start]
            var region: Array[Vector2i] = []
            visited[start] = true

            # Flood-fill the unexplored region
            while not queue.is_empty():
                var current = queue.pop_front()
                region.append(current)

                for dir in directions:
                    var next = current + dir

                    if cave_grid[next.x][next.y] == 0 and not visited.has(next):
                        visited[next] = true
                        queue.append(next)

            # Find the closest accessible frontier in this region
            var nearest_point = Vector2.ZERO
            var nearest_distance = INF

            for cell in region:
                var has_mapped_neighbour = false

                for dir in directions:
                    var nx = cell.x + dir.x
                    var ny = cell.y + dir.y

                    if cave_grid[nx][ny] == 2:
                        has_mapped_neighbour = true
                        break

                if has_mapped_neighbour:
                    var point = Vector2(cell.x, cell.y) * TILE_SIZE
                    var distance = world_pos.distance_to(point)

                    if distance < nearest_distance:
                        nearest_distance = distance
                        nearest_point = point

                # Score the region
            if nearest_point != Vector2.ZERO:
                var score = float(region.size()) / (nearest_distance + TILE_SIZE)

                # Penalise regions already targeted by other jellyfish
                for jelly_id in frontier_claims:
                    if requester != null and jelly_id == requester.get_instance_id():
                        continue

                    var claimed_target: Vector2 = frontier_claims[jelly_id]

                    if nearest_point.distance_to(claimed_target) < TILE_SIZE * 8:
                        score *= 0.4

                if score > best_score:
                    best_score = score
                    best_frontier = nearest_point

    return best_frontier

func get_astar_path(start_world: Vector2, target_world: Vector2) -> PackedVector2Array:
    var astar = AStarGrid2D.new()

    # Configure the grid
    astar.region = Rect2i(0, 0, MAP_WIDTH, MAP_HEIGHT)
    astar.cell_size = Vector2(TILE_SIZE, TILE_SIZE)
    astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER

    astar.update()

    # Mark rock walls as blocked
    for x in range(MAP_WIDTH):
        for y in range(MAP_HEIGHT):
            if cave_grid[x][y] == 1:
                astar.set_point_solid(Vector2i(x, y), true)

    # Convert world positions into grid coordinates
    var start_cell = Vector2i(
        int(start_world.x / TILE_SIZE),
        int(start_world.y / TILE_SIZE)
    )

    var target_cell = Vector2i(
        int(target_world.x / TILE_SIZE),
        int(target_world.y / TILE_SIZE)
    )

    # Check whether the positions are inside the grid
    if not astar.region.has_point(start_cell):
        return PackedVector2Array()

    if not astar.region.has_point(target_cell):
        return PackedVector2Array()

    # Calculate the path
    var grid_path = astar.get_id_path(start_cell, target_cell)

    # Convert grid coordinates into world positions
    var world_path = PackedVector2Array()

    for point in grid_path:
        var world_point = (
            Vector2(point) + Vector2(0.5, 0.5)
        ) * TILE_SIZE

        world_path.append(world_point)

    return world_path

func claim_frontier(jellyfish: Node2D, target: Vector2) -> void:
    frontier_claims[jellyfish.get_instance_id()] = target


func release_frontier(jellyfish: Node2D) -> void:
    frontier_claims.erase(jellyfish.get_instance_id())

func get_nearest_jellyfish(position: Vector2, requester: Node2D) -> Node2D:
    var nearest_jellyfish: Node2D = null
    var shortest_distance = INF

    for jelly in get_tree().get_nodes_in_group("jellyfish_swarm"):
        if jelly == requester:
            continue

        var distance = position.distance_to(jelly.global_position)

        if distance < shortest_distance:
            shortest_distance = distance
            nearest_jellyfish = jelly

    return nearest_jellyfish

func is_in_own_voronoi_region(position: Vector2, requester: Node2D) -> bool:
    var own_id = requester.get_instance_id()

    if not voronoi_seed_positions.has(own_id):
        return false

    var own_seed: Vector2 = voronoi_seed_positions[own_id]
    var own_distance = position.distance_to(own_seed)

    for jelly_id in voronoi_seed_positions:
        if jelly_id == own_id:
            continue

        var other_seed: Vector2 = voronoi_seed_positions[jelly_id]
        var other_distance = position.distance_to(other_seed)

        if other_distance < own_distance:
            return false

    return true

func get_voronoi_target(requester: Node2D) -> Vector2:
    var visited = {}
    var best_target = Vector2.ZERO
    var best_score = -INF

    var directions = [
        Vector2i(1, 0),
        Vector2i(-1, 0),
        Vector2i(0, 1),
        Vector2i(0, -1)
    ]

    # Find connected unexplored regions
    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):

            var start = Vector2i(x, y)

            if cave_grid[x][y] != 0 or visited.has(start):
                continue

            if not is_in_own_voronoi_region(
                Vector2(x, y) * TILE_SIZE, requester
            ):
                continue

            var queue: Array[Vector2i] = [start]
            var region: Array[Vector2i] = []
            visited[start] = true

            # Flood-fill the region
            while not queue.is_empty():
                var current = queue.pop_front()
                region.append(current)

                for dir in directions:
                    var next = current + dir

                    if next.x < 1 or next.x >= MAP_WIDTH - 1:
                        continue
                    if next.y < 1 or next.y >= MAP_HEIGHT - 1:
                        continue

                    if visited.has(next):
                        continue

                    if cave_grid[next.x][next.y] != 0:
                        continue

                    var next_position = Vector2(next.x, next.y) * TILE_SIZE

                    if not is_in_own_voronoi_region(next_position, requester):
                        continue

                    visited[next] = true
                    queue.append(next)

            # Find the closest cell in this region
            var nearest_point = Vector2.ZERO
            var nearest_distance = INF

            for cell in region:
                var point = Vector2(cell.x, cell.y) * TILE_SIZE
                var distance = requester.global_position.distance_to(point)

                if distance < nearest_distance:
                    nearest_distance = distance
                    nearest_point = point

            # Score the region
            if nearest_point != Vector2.ZERO:
                var score = float(region.size()) / (
                    nearest_distance + TILE_SIZE
                )

                if score > best_score:
                    best_score = score
                    best_target = nearest_point

    return best_target


func generate_voronoi_territories() -> void:
    voronoi_territory_cells.clear()

    # Create an empty territory for every jellyfish
    for jelly_id in voronoi_seed_positions:
        voronoi_territory_cells[jelly_id] = []

    # Assign every water cell to its nearest jellyfish
    for x in range(1, MAP_WIDTH - 1):
        for y in range(1, MAP_HEIGHT - 1):

            if cave_grid[x][y] == 1:
                continue

            var cell_position = Vector2(x, y) * TILE_SIZE
            var nearest_id = -1
            var shortest_distance = INF

            for jelly_id in voronoi_seed_positions:
                var seed_position: Vector2 = voronoi_seed_positions[jelly_id]
                var distance = cell_position.distance_to(seed_position)

                if distance < shortest_distance:
                    shortest_distance = distance
                    nearest_id = jelly_id

            if nearest_id != -1:
                voronoi_territory_cells[nearest_id].append(Vector2i(x, y))

    print("Voronoi territories generated: ", voronoi_territory_cells.size())

func get_territory_coverage(jelly_id: int) -> float:
    if not voronoi_territory_cells.has(jelly_id):
        return 0.0

    var territory: Array = voronoi_territory_cells[jelly_id]

    if territory.is_empty():
        return 100.0

    var explored_cells = 0

    for cell in territory:
        if cave_grid[cell.x][cell.y] == 2:
            explored_cells += 1

    return (float(explored_cells) / territory.size()) * 100.0

func reassign_voronoi_territory(requester: Node2D) -> bool:
    var requester_id = requester.get_instance_id()

    var best_destination_id = -1
    var largest_unexplored_count = 0
    var best_cell = Vector2i(-1, -1)
    var best_cell_distance = -INF

    # Find the territory with the most unexplored water
    for jelly_id in voronoi_territory_cells:
        if jelly_id == requester_id:
            continue

        var territory: Array = voronoi_territory_cells[jelly_id]
        var unexplored_count = 0
        var candidate_cell = Vector2i(-1, -1)
        var farthest_distance = -INF

        for cell in territory:
            if cave_grid[cell.x][cell.y] != 0:
                continue

            unexplored_count += 1

            var seed_position: Vector2 = voronoi_seed_positions[jelly_id]
            var cell_position = Vector2(cell.x, cell.y) * TILE_SIZE
            var distance = cell_position.distance_to(seed_position)

            if distance > farthest_distance:
                farthest_distance = distance
                candidate_cell = cell

        if unexplored_count > largest_unexplored_count:
            largest_unexplored_count = unexplored_count
            best_destination_id = jelly_id
            best_cell = candidate_cell
            best_cell_distance = farthest_distance

    if best_destination_id == -1:
        return false

    # Move the requester's seed into the selected unexplored territory
    var new_position = (Vector2(best_cell) + Vector2(0.5, 0.5)) * TILE_SIZE
    voronoi_seed_positions[requester_id] = new_position

    # Recalculate all territory boundaries
    generate_voronoi_territories()

    print("Jellyfish reassigned to a new Voronoi territory.")

    return true
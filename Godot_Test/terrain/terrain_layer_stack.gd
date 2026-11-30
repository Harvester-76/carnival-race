extends Resource
class_name TerrainLayerStack

## Elevation where the first stratum begins. Later strata start cumulatively.
@export var base_height_m := 0.0
## Ordered bottom-to-top geological sequence. Materials may be reused.
@export var strata: Array[TerrainStratum] = []
@export var slope_tint := Color("A8805C")
@export_range(0.0, 1.0, 0.01) var slope_tint_strength := 0.48
@export_range(0.0, 1.0, 0.01) var steep_slope_darkening := 0.30
## Textured layers (red rock): relief strength, 1 = as authored in each stratum.
@export_range(0.0, 3.0, 0.05) var rock_relief := 0.75
## Textured layers: 1 = raw albedo map, lower = flatter colour.
@export_range(0.0, 1.0, 0.05) var rock_contrast := 1.0
## Textured layers: fine grain (the same map tiled 8x finer) relative to the large relief.
@export_range(0.0, 1.0, 0.05) var rock_grain := 0.25
## Textured layers: +/- color drift over 50 m-3 km; hides the tiling.
@export_range(0.0, 0.5, 0.01) var color_variation := 0.22

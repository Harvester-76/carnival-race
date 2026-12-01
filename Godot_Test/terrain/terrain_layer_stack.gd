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
## Beds: thick layers are split by height into beds whose thickness and recess are
## fixed by an integer hash, so the horizontal bands are identical on every machine.
@export_range(20.0, 2000.0, 5.0, "suffix:m") var bed_min_m := 110.0
@export_range(20.0, 2000.0, 5.0, "suffix:m") var bed_max_m := 230.0
## Recess of the softest bed (m): sets the shadowing and the normal tilt at bed edges.
@export_range(0.0, 300.0, 1.0, "suffix:m") var bed_recess_m := 55.0
## Height of the transition between neighbouring beds (m): smaller = sharper ledges.
@export_range(2.0, 120.0, 1.0, "suffix:m") var bed_transition_m := 50.0
## Beds: strength of the normal tilt at bed edges (lit ledges, shadowed overhangs).
@export_range(0.0, 3.0, 0.05) var bed_edge_strength := 1.0
## Beds: darkening of the most recessed bed; 0 = off.
@export_range(0.0, 1.0, 0.01) var bed_darkening := 0.50
## Beds: strength of the shadow a hard bed casts onto the softer bed below it
## (drawn into the albedo, depends on the sun and on where the wall faces); 0 = off.
@export_range(0.0, 1.0, 0.01) var bed_shadow := 0.7

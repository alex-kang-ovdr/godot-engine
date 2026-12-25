@tool
class_name MotionDeployManifest
extends Resource

# Cooked deployment manifest generated alongside .res / .scn / .anim.res assets.

@export var schema_version: int = 1
@export var cooked_at_iso: String = ""
@export var entries: Dictionary = {} # character_id -> {character_res, st_res, ragdoll_res, model_scn, bundle_res, semantic_hash}
@export var asset_stats: Dictionary = {} # raw_glb_bytes, cooked_models_bytes, cooked_anims_bytes, cooked_meta_bytes

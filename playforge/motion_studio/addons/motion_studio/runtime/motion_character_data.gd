@tool
class_name MotionCharacterData
extends Resource

# Compiled MotionFlow v6 Character binary resource (*.character.res).
# References model_scene (PackedScene .scn), compressed bundle AnimationLibraries (*.anim.res),
# MotionStateMachineData (*.st.res), and optional MotionRagdollData (*.ragdoll.res).

@export var format_version: int = 1
@export var character_id: String = ""
@export var character_name: String = ""
@export var asset_name: String = ""
@export var skeleton_id: String = ""
@export var model_scene_path: String = ""
@export var st_data_path: String = ""
@export var ragdoll_data_path: String = ""
@export var script_path: String = ""
@export var semantic_hash: String = ""
@export var run_speed_override: float = -1.0

# Bundle name -> cooked res://.cooked/Anims/<Char>/<bundle>.anim.res path
@export var clip_bundle_paths: Dictionary = {}
# Clip name -> bundle name
@export var clip_to_bundle: Dictionary = {}
# State slot -> clip name
@export var clip_bindings: Dictionary = {}

@export var bone_map: Dictionary = {}
@export var rig_modifiers: Dictionary = {}
@export var attachments: Dictionary = {}
@export var animation_sets: Dictionary = {}
@export var animation_bundles: Dictionary = {}
@export var active_anim_set: String = ""
@export var active_anim_bundle: String = ""
@export var viewers: Dictionary = {}
@export var rig_digest: String = ""

"""Extract full-resolution PNG textures from uncooked UE 4.19 Paragon .uasset files
and generate materials.json manifests for ParagonMaterialLibrary across all collected
Paragon characters (sparrow_rogue, countess_shogun, countess_default, gideon_default,
sparrow_default).

In UE 4.19 uncooked Texture2D assets, the first PNG bytes near the start of the
file are a 256x256 editor thumbnail. The full-resolution lossless PNG source is
stored inside a zlib-chunked block starting with magic 0x9E2A83C1. Those PNGs are
written in BGRA byte order by UE4 TSF_BGRA8; this script writes a `.needs_swap_rb`
marker in each output folder where fresh PNGs were extracted so `resize_textures.gd
--swap-rb` converts each folder exactly once (idempotently).

Run:
  py -3 -X utf8 extract_paragon_textures.py [--character all|<id>] [--force]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import struct
import zlib

PARAGON_ROOT = Path(r"D:\Github\output\ParagonAssets-20261220_135757_628369")
SKIN_CATALOG_ROOT = Path(r"D:\Github\output\ParagonSkinCatalog\asset_sources")
TEX_OUT_ROOT = Path(__file__).resolve().parents[3] / "local" / "paragon_textures"

CHUNK_MAGIC = 0x9E2A83C1
MAGIC_BYTES = struct.pack("<Q", CHUNK_MAGIC)
PNG_SIG = b"\x89PNG\r\n\x1a\n"

SHARED_DETAIL_TEXTURES: dict[str, str] = {
    "T_Whool01_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Fabric\T_Whool01_N.uasset",
    "T_FineFabric01_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Fabric\T_FineFabric01_N.uasset",
    "T_Folds_Silk_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Fabric\T_Folds_Silk_N.uasset",
    "T_ML_FineLeather01_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Leather\T_ML_FineLeather01_N.uasset",
    "T_Metal_SandCast_Med_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Metal\T_Metal_SandCast_Med_N.uasset",
    "T_Brushed_Copper_N": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Metal\T_Brushed_Copper_N.uasset",
    "T_Pore_Normals2": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Skin\T_Pore_Normals2.uasset",
    "T_Pore_Specular": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Skin\T_Pore_Specular.uasset",
}

SPARROW_ROGUE_TEXTURES: dict[str, str] = {
    "T_Sparrow_Rogue_CloakHat_RGB": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_CloakHat_RGB.uasset",
    "T_Sparrow_Rogue_CloakHat_N": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_CloakHat_N.uasset",
    "T_Sparrow_Rogue_CloakHat_Mask1": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_CloakHat_Mask1.uasset",
    "T_Sparrow_Rogue_Torso_Arms_RGB": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_Torso_Arms_RGB.uasset",
    "T_Sparrow_Rogue_ArmTorsoBelt_N": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_ArmTorsoBelt_N.uasset",
    "T_Sparrow_Rogue_Torso_Arms_Mask": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_Torso_Arms_Mask.uasset",
    "T_Sparrow_Legs_Rogue_Hands_RGB": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Legs_Rogue_Hands_RGB.uasset",
    "T_Sparrow_Legs_Hands_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_N.uasset",
    "T_Sparrow_Rouge_Legs_Hands_MASK": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rouge_Legs_Hands_MASK.uasset",
    "T_Sparrow_Rogue_Legs_Hands_MASK2": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_Legs_Hands_MASK2.uasset",
    "T_Sparrow_Rogue_ChestandBag_RGB": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_ChestandBag_RGB.uasset",
    "T_Sparrow_ChestandBag_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ChestandBag_N.uasset",
    "T_Sparrow_Rogue_ChestandBag_MASK": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rogue_ChestandBag_MASK.uasset",
    "T_Sparrow_Rouge_ChestandBag_MASK2": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_Sparrow_Rouge_ChestandBag_MASK2.uasset",
    "T_Sparrow_Head_D": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_D.uasset",
    "T_Sparrow_head_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_head_N.uasset",
    "T_Sparrow_Head_Spec": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_Spec.uasset",
    "T_Sparrow_Head_RGBA": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_RGBA.uasset",
    "T_SparrowHair_Flow": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_SparrowHair_Flow.uasset",
    "T_Sparrow_Alfa": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Alfa.uasset",
    "T_Sparrow_Depth": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Depth.uasset",
    "T_Sparrow_Roots": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Roots.uasset",
    "T_Sparrow_ID": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ID.uasset",
    "T_Sparrow_Hairmass_occlusion": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Hairmass_occlusion.uasset",
    "T_Sparrow_Eye_D": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Synthetics\T_Sparrow_Eye_D.uasset",
    "T_EyeIrisBaseColor_Sparrow": r"Sparrow\rogue\Texture\global\Characters\Global\Eyes\Textures\Special\T_EyeIrisBaseColor_Sparrow.uasset",
    "T_Sparrow_Eyelashes_D": r"Sparrow\rogue\Texture\global\Characters\Global\Eyelash\T_Sparrow_Eyelashes_D.uasset",
    "T_TeethAndTongue_D": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_TeethAndTongue_D.uasset",
    "T_TeethAndTongue_N": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_TeethAndTongue_N.uasset",
    "T_Sparrow_grad_Demo": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Heroes\Sparrow\Textures\T_Sparrow_grad_Demo.uasset",
    "T_EyeIrisBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_2.uasset",
    "T_EyeIrisBaseColor_Example_4": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_4.uasset",
    "T_EyeScleraBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeScleraBaseColor_Example_2.uasset",
}

SPARROW_DEFAULT_TEXTURES: dict[str, str] = {
    "T_Sparrow_Torso_Arms_RGB": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Torso_Arms_RGB.uasset",
    "T_Sparrow_Torso_Arms_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Torso_Arms_N.uasset",
    "T_Sparrow_Torso_Arms_Mask": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Torso_Arms_Mask.uasset",
    "T_Sparrow_Legs_Hands_RGB": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_RGB.uasset",
    "T_Sparrow_Legs_Hands_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_N.uasset",
    "T_Sparrow_Legs_Hands_MASK": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_MASK.uasset",
    "T_Sparrow_Legs_Hands_MASK2": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_MASK2.uasset",
    "T_Sparrow_ChestandBag_RGB": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ChestandBag_RGB.uasset",
    "T_Sparrow_ChestandBag_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ChestandBag_N.uasset",
    "T_Sparrow_ChestandBag_MASK": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ChestandBag_MASK.uasset",
    "T_Sparrow_ChestandBag_MASK2": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ChestandBag_MASK2.uasset",
    "T_Sparrow_Head_D": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_D.uasset",
    "T_Sparrow_head_N": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_head_N.uasset",
    "T_Sparrow_Head_Spec": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_Spec.uasset",
    "T_Sparrow_Head_RGBA": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Head_RGBA.uasset",
    "T_SparrowHair_Flow": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_SparrowHair_Flow.uasset",
    "T_Sparrow_Alfa": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Alfa.uasset",
    "T_Sparrow_Depth": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Depth.uasset",
    "T_Sparrow_Roots": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Roots.uasset",
    "T_Sparrow_ID": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_ID.uasset",
    "T_Sparrow_Hairmass_occlusion": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Hairmass_occlusion.uasset",
    "T_Sparrow_Eye_D": r"Sparrow\rogue\Texture\global\Characters\Global\MaterialLayers\Synthetics\T_Sparrow_Eye_D.uasset",
    "T_EyeIrisBaseColor_Sparrow": r"Sparrow\rogue\Texture\global\Characters\Global\Eyes\Textures\Special\T_EyeIrisBaseColor_Sparrow.uasset",
    "T_Sparrow_Eyelashes_D": r"Sparrow\rogue\Texture\global\Characters\Global\Eyelash\T_Sparrow_Eyelashes_D.uasset",
    "T_TeethAndTongue_D": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_TeethAndTongue_D.uasset",
    "T_TeethAndTongue_N": r"Sparrow\rogue\Texture\skin\Characters\Heroes\Sparrow\Skins\Rogue\Textures\T_TeethAndTongue_N.uasset",
    "T_Feather_D": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Feather_D.uasset",
    "T_Sparrow_Torso_Arms_ClothRoughnessRGB": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Torso_Arms_ClothRoughnessRGB.uasset",
    "T_Sparrow_Legs_Hands_Roughness_RGB": r"Sparrow\rogue\Texture\hero_base\Characters\Heroes\Sparrow\Textures\T_Sparrow_Legs_Hands_Roughness_RGB.uasset",
    "T_Sparrow_grad_Demo": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Heroes\Sparrow\Textures\T_Sparrow_grad_Demo.uasset",
    "T_EyeIrisBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_2.uasset",
    "T_EyeIrisBaseColor_Example_4": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_4.uasset",
    "T_EyeScleraBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonSparrow\Characters\Global\Eyes\Textures\Example\T_EyeScleraBaseColor_Example_2.uasset",
}

COUNTESS_SHOGUN_TEXTURES: dict[str, str] = {
    "T_ShoGun_Upper_RGBA": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Upper_RGBA.uasset",
    "T_ShoGun_Upper_MASK01": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Upper_MASK01.uasset",
    "T_ShoGun_Upper_MASK02": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Upper_MASK02.uasset",
    "T_Countess_Shogun_Upper_N": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_Countess_Shogun_Upper_N.uasset",
    "T_ShoGun_Lower_RGBA": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Lower_RGBA.uasset",
    "T_ShoGun_Lower_MASK01": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Lower_MASK01.uasset",
    "T_ShoGun_Lower_MASK02": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_Lower_MASK02.uasset",
    "T_Countess_Shogun_Lower_N": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_Countess_Shogun_Lower_N.uasset",
    "T_ShoGun_ShoulderHead_RGBA": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_ShoulderHead_RGBA.uasset",
    "T_ShoGun_ShoulderHead_MASK01": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_ShoulderHead_MASK01.uasset",
    "T_ShoGun_ShoulderHead_MASK02": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_ShoGun_ShoulderHead_MASK02.uasset",
    "T_Shogun_ShoulderHead_D": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_Shogun_ShoulderHead_D.uasset",
    "T_Shogun_ShoulderHead_N": r"Countess\shogun\Texture\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Textures\T_Shogun_ShoulderHead_N.uasset",
    "T_Countess_Head_shoulders_color_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_color_DEMO.uasset",
    "T_Countess_Head_shoulders_Color_00": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_Color_00.uasset",
    "T_Countess_Head_shoulders_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_Mask.uasset",
    "T_Countess_Head_shoulders_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_normals_DEMO.uasset",
    "T_Countess_Sword_Holster_RGB": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_Holster_RGB.uasset",
    "T_Countess_Sword_Holster_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_Holster_Mask.uasset",
    "T_Countess_Sword_holster_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_holster_normals_DEMO.uasset",
    "T_FemaleHairSet01_Opacity": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Opacity.uasset",
    "T_FemaleHairSet01_Roots": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Roots.uasset",
    "T_FemaleHairSet01_Depth": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Depth.uasset",
    "T_FemaleHairSet01_ID": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_ID.uasset",
    "T_Countess_Eye_D": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Eye_D.uasset",
    "T_Countess_UE4_Demo_Eye_Iris": r"Countess\shogun\Texture\global\Characters\Global\Eyes\Textures\Special\T_Countess_UE4_Demo_Eye_Iris.uasset",
    "T_Universal_Eyelashes_D": r"Countess\shogun\Texture\global\Characters\Global\Eyelash\T_Universal_Eyelashes_D.uasset",
    "T_TeethAndTongue_D2": r"Countess\shogun\Texture\global\Characters\Global\Mouth\Textures\T_TeethAndTongue_D2.uasset",
    "T_TeethAndTongue_N": r"Countess\shogun\Texture\global\Characters\Global\Mouth\Textures\T_TeethAndTongue_N.uasset",
    "T_Count_hair_mask_demo": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Hair\SharedHairContent\Dye_MaskGradients\T_Count_hair_mask_demo.uasset",
    "T_EyeIrisBaseColor_Example_3": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_3.uasset",
    "T_EyeScleraBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Eyes\Textures\Example\T_EyeScleraBaseColor_Example_2.uasset",
}

COUNTESS_DEFAULT_TEXTURES: dict[str, str] = {
    "T_Countess_Upper_body_RGB": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Upper_body_RGB.uasset",
    "T_Countess_Upper_body_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Upper_body_Mask.uasset",
    "T_Countess_Upper_body_Mask1": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Upper_body_Mask1.uasset",
    "T_Countess_Upper_body_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Upper_body_normals_DEMO.uasset",
    "T_Countess_Lower_body_RGB": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lower_body_RGB.uasset",
    "T_Countess_Lower_body_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lower_body_Mask.uasset",
    "T_Countess_Lower_body_Mask1": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lower_body_Mask1.uasset",
    "T_Countess_Lower_body_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lower_body_normals_DEMO.uasset",
    "T_Countess_Head_shoulders_color_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_color_DEMO.uasset",
    "T_Countess_Head_shoulders_Color_00": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_Color_00.uasset",
    "T_Countess_Head_shoulders_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_Mask.uasset",
    "T_Countess_Head_shoulders_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Head_shoulders_normals_DEMO.uasset",
    "T_Countess_Sword_Holster_RGB": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_Holster_RGB.uasset",
    "T_Countess_Sword_Holster_Mask": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_Holster_Mask.uasset",
    "T_Countess_Sword_holster_normals_DEMO": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Sword_holster_normals_DEMO.uasset",
    "T_Countess_Lace_Alpha": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lace_Alpha.uasset",
    "T_Countess_Lace_N": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Lace_N.uasset",
    "T_FemaleHairSet01_Opacity": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Opacity.uasset",
    "T_FemaleHairSet01_Roots": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Roots.uasset",
    "T_FemaleHairSet01_Depth": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_Depth.uasset",
    "T_FemaleHairSet01_ID": r"Countess\shogun\Texture\global\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_FemaleHairSet01_ID.uasset",
    "T_Countess_Eye_D": r"Countess\shogun\Texture\hero_base\Characters\Heroes\Countess\Textures\T_Countess_Eye_D.uasset",
    "T_Countess_UE4_Demo_Eye_Iris": r"Countess\shogun\Texture\global\Characters\Global\Eyes\Textures\Special\T_Countess_UE4_Demo_Eye_Iris.uasset",
    "T_Universal_Eyelashes_D": r"Countess\shogun\Texture\global\Characters\Global\Eyelash\T_Universal_Eyelashes_D.uasset",
    "T_TeethAndTongue_D2": r"Countess\shogun\Texture\global\Characters\Global\Mouth\Textures\T_TeethAndTongue_D2.uasset",
    "T_TeethAndTongue_N": r"Countess\shogun\Texture\global\Characters\Global\Mouth\Textures\T_TeethAndTongue_N.uasset",
    "T_Count_Hair_DyeMask": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Hair\SharedHairContent\FemaleHairSet01\T_Count_Hair_DyeMask.uasset",
    "T_EyeIrisBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Eyes\Textures\Example\T_EyeIrisBaseColor_Example_2.uasset",
    "T_EyeScleraBaseColor_Example_2": SKIN_CATALOG_ROOT / r"ParagonCountess\Characters\Global\Eyes\Textures\Example\T_EyeScleraBaseColor_Example_2.uasset",
}


def parse_png_ihdr(png: bytes) -> tuple[int, int, int, int]:
    if png[:8] != PNG_SIG:
        raise ValueError("Not a valid PNG payload")
    return struct.unpack_from(">IIBB", png, 16)


def extract_fullres_png(uasset_path: Path) -> bytes:
    data = uasset_path.read_bytes()
    best_png: bytes | None = None
    best_pixels = -1
    search_from = 8
    while True:
        idx = data.find(MAGIC_BYTES, search_from)
        if idx < 0 or idx + 32 > len(data):
            break
        search_from = idx + 4
        magic, block_size, comp_total, uncomp_total = struct.unpack_from("<4q", data, idx)
        if (
            magic != CHUNK_MAGIC or block_size <= 0 or block_size > 16 * 1024 * 1024
            or comp_total <= 0 or uncomp_total <= 0 or uncomp_total > 256 * 1024 * 1024
        ):
            continue
        nblocks = (uncomp_total + block_size - 1) // block_size
        table_end = idx + 32 + nblocks * 16
        if table_end + comp_total > len(data):
            continue
        blocks = []
        ok = True; sc = 0; su = 0
        for b in range(nblocks):
            cs, us = struct.unpack_from("<2q", data, idx + 32 + b * 16)
            if cs <= 0 or us <= 0 or us > block_size:
                ok = False; break
            blocks.append((cs, us)); sc += cs; su += us
        if not ok or sc != comp_total or su != uncomp_total:
            continue
        try:
            parts = []; off = table_end
            for cs, us in blocks:
                dec = zlib.decompress(data[off : off + cs])
                if len(dec) != us:
                    ok = False; break
                parts.append(dec); off += cs
            if not ok:
                continue
            blob = b"".join(parts)
            if blob.startswith(PNG_SIG):
                w, h, _bd, _ct = parse_png_ihdr(blob)
                if w * h > best_pixels:
                    best_pixels = w * h; best_png = blob
        except zlib.error:
            continue
    if best_png is not None:
        return best_png
    pos = data.find(PNG_SIG, 8192)
    if pos >= 0:
        end = data.find(b"IEND\xaeB`\x82", pos)
        if end >= 0:
            cand = data[pos : end + 8]
            parse_png_ihdr(cand)
            return cand
    # Last resort: accept embedded thumbnail PNG if fullres zlib chunk is absent
    pos = data.find(PNG_SIG, 0)
    if pos >= 0:
        end = data.find(b"IEND\xaeB`\x82", pos)
        if end >= 0:
            cand = data[pos : end + 8]
            parse_png_ihdr(cand)
            return cand
    raise ValueError(f"Could not locate PNG in {uasset_path}")


def build_manifest() -> dict[str, object]:
    # Backwards-compatible alias for Sparrow Rogue manifest
    return build_sparrow_rogue_manifest()


def build_sparrow_rogue_manifest() -> dict[str, object]:
    cloak_mat = {
        "shader": "layered_pbr",
        "textures": {
            "tex_rgb": "T_Sparrow_Rogue_CloakHat_RGB.png",
            "tex_normal": "T_Sparrow_Rogue_CloakHat_N.png",
            "tex_mask1": "T_Sparrow_Rogue_CloakHat_Mask1.png",
        },
        "params": {
            "ue_normal_flip_y": True, "normal_strength": 1.0, "rgb_mode": 0,
            "ao_strength": 0.68, "wear_strength": 0.06, "grime_strength": 0.12,
            "scratch_strength": 0.08,
            "detail_tile": 26.0, "detail_strength": 0.78,
            "fuzz_core_darkness": 0.24, "fuzz_power": 2.2,
            "silk_sheen_color": [0.22, 0.20, 0.16], "silk_sheen_strength": 0.08,
            "l0_sheen": 0.05, "weave_scale": 110.0, "weave_bump_strength": 0.14,
            "rim_color": [0.85, 0.78, 0.66], "rim_strength": 0.01, "albedo_gain": 1.0,
        },
        "layers": {
            "l0_bg": {"color": [0.135, 0.126, 0.096], "pbr": [0.0, 0.90, 0.16, 1.0]},
            "l1_m1r": {"src": "M1.R", "color": [0.065, 0.052, 0.038], "pbr": [0.0, 0.50, 0.48, 0.0]},
            "l2_m1g": {"src": "M1.G", "color": [0.24, 0.23, 0.18], "pbr": [0.0, 0.62, 0.36, 3.0]},
            "l3_m1b": {"src": "M1.B", "color": [0.72, 0.56, 0.28], "pbr": [0.66, 0.22, 0.94, 4.0]},
        },
    }
    return {
        "version": 1, "character": "Sparrow_Rogue", "linearColors": True,
        "materials": {
            "M00_Head": {
                "shader": "skin",
                "textures": {"tex_albedo": "T_Sparrow_Head_D.png", "tex_normal": "T_Sparrow_head_N.png", "tex_spec": "T_Sparrow_Head_Spec.png", "tex_rgba": "T_Sparrow_Head_RGBA.png"},
                "params": {"ue_normal_flip_y": True, "normal_strength": 0.85, "base_tint": [1.0, 0.92, 0.88], "sss_color": [0.76, 0.28, 0.18], "sss_strength": 0.18, "wrap_amount": 0.20, "diffuse_exposure": 0.82, "roughness_base": 0.52, "spec_intensity": 0.38, "pore_tile": 22.0, "pore_strength": 0.40, "rim_strength": 0.01},
            },
            "M01_ChestAndPack": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_Rogue_ChestandBag_RGB.png", "tex_normal": "T_Sparrow_ChestandBag_N.png", "tex_mask1": "T_Sparrow_Rogue_ChestandBag_MASK.png", "tex_mask2": "T_Sparrow_Rouge_ChestandBag_MASK2.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.06, "grime_strength": 0.12, "detail_tile": 24.0, "silk_sheen_color": [0.24, 0.21, 0.16], "silk_sheen_strength": 0.06, "weave_scale": 96.0, "weave_bump_strength": 0.12, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.042, 0.042, 0.038], "pbr": [0.0, 0.88, 0.18, 2.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.095, 0.092, 0.080], "pbr": [0.0, 0.62, 0.38, 3.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.76, 0.58, 0.28], "pbr": [0.66, 0.20, 0.96, 4.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.075, 0.056, 0.040], "pbr": [0.0, 0.48, 0.50, 0.0]},
                    "l5_m2r": {"src": "M2.R", "color": [0.038, 0.034, 0.028], "pbr": [0.0, 0.44, 0.52, 0.0]},
                    "l6_m2g": {"src": "M2.G", "color": [0.76, 0.58, 0.28], "pbr": [0.66, 0.20, 0.96, 4.0]},
                },
            },
            "M02_TorsoArms": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_Rogue_Torso_Arms_RGB.png", "tex_normal": "T_Sparrow_Rogue_ArmTorsoBelt_N.png", "tex_mask1": "T_Sparrow_Rogue_Torso_Arms_Mask.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.05, "grime_strength": 0.10, "detail_tile": 26.0, "l0_sheen": 0.05, "weave_scale": 108.0, "weave_bump_strength": 0.14, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.042, 0.042, 0.038], "pbr": [0.0, 0.90, 0.16, 1.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.095, 0.092, 0.080], "pbr": [0.0, 0.86, 0.18, 2.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.16, 0.15, 0.13], "pbr": [0.0, 0.82, 0.20, 2.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.76, 0.58, 0.28], "pbr": [0.66, 0.20, 0.96, 4.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.036, 0.036, 0.034], "pbr": [0.0, 0.90, 0.16, 1.0]},
                },
            },
            "M03_LegsandHands": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_Legs_Rogue_Hands_RGB.png", "tex_normal": "T_Sparrow_Legs_Hands_N.png", "tex_mask1": "T_Sparrow_Rouge_Legs_Hands_MASK.png", "tex_mask2": "T_Sparrow_Rogue_Legs_Hands_MASK2.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.06, "grime_strength": 0.12, "detail_tile": 26.0, "weave_scale": 100.0, "weave_bump_strength": 0.12, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.030, 0.030, 0.030], "pbr": [0.0, 0.46, 0.54, 0.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.048, 0.046, 0.042], "pbr": [0.0, 0.80, 0.22, 2.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.045, 0.042, 0.038], "pbr": [0.0, 0.48, 0.52, 0.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.76, 0.58, 0.28], "pbr": [0.66, 0.20, 0.96, 4.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.035, 0.034, 0.032], "pbr": [0.0, 0.46, 0.54, 0.0]},
                    "l5_m2r": {"src": "M2.R", "color": [0.065, 0.052, 0.040], "pbr": [0.0, 0.40, 0.58, 0.0]},
                    "l6_m2g": {"src": "M2.G", "color": [0.085, 0.062, 0.044], "pbr": [0.0, 0.40, 0.56, 0.0]},
                },
            },
            "M04_TeethAndTongue": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_TeethAndTongue_D.png", "tex_normal": "T_TeethAndTongue_N.png"}, "params": {"ue_normal_flip_y": True, "rgb_mode": 1, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.65, 0.58, 0.55], "pbr": [0.0, 0.32, 0.62, 0.0]}}},
            "M05_EyeLash": {"shader": "eyelash", "textures": {"tex_albedo": "T_Sparrow_Eyelashes_D.png"}, "params": {"lash_color": [0.03, 0.02, 0.015], "alpha_scissor": 0.35}},
            "M06_InnerEye": {"shader": "eye", "textures": {"tex_eye_albedo": "T_EyeScleraBaseColor_Example_2.png", "tex_iris_override": "T_EyeIrisBaseColor_Example_4.png"}, "params": {"iris_tint": [1.0, 1.0, 1.0], "sclera_tint": [0.9, 0.9, 0.9], "iris_brightness": 0.8, "iris_radius": 0.16, "pupil_scale": 0.36, "parallax_depth": 0.024, "cornea_roughness": 0.032, "limbus_darkening": 0.58, "eyelid_ao_min": 0.85}},
            "M08_Cloak": cloak_mat,
            "M09_Hairsheets": {"shader": "hair", "textures": {"tex_alpha": "T_Sparrow_Alfa.png", "tex_roots": "T_Sparrow_Roots.png", "tex_depth": "T_Sparrow_Depth.png", "tex_id": "T_Sparrow_ID.png", "tex_flow": "T_SparrowHair_Flow.png", "tex_occlusion": "T_Sparrow_Hairmass_occlusion.png"}, "params": {"root_color": [0.42, 0.10, 0.004], "mid_color": [0.54, 0.105, 0.010], "tip_color": [0.60, 0.105, 0.018], "hair_brightness": 1.0, "tip_curve_power": 1.0, "specular_tint": [1.0, 0.62, 0.30], "alpha_scissor": 0.33, "spec_strength": 0.26, "secondary_tint_mix": 0.78, "roughness_val": 0.44}},
            "M11_Arrow": {"shader": "layered_pbr", "textures": {}, "params": {"rgb_mode": 0, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.22, 0.18, 0.14], "pbr": [0.35, 0.38, 0.65, 4.0]}}},
            "M12_String": {"shader": "eyelash", "textures": {}, "params": {"lash_color": [0.0, 0.0, 0.0], "alpha_scissor": 0.05}},
            "M14_CloakHood": cloak_mat,
            "M16_CloakStraps": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_Sparrow_Rogue_CloakHat_RGB.png", "tex_normal": "T_Sparrow_Rogue_CloakHat_N.png", "tex_mask1": "T_Sparrow_Rogue_CloakHat_Mask1.png"}, "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.08, "grime_strength": 0.12, "detail_tile": 24.0, "weave_bump_strength": 0.06, "rim_strength": 0.01, "albedo_gain": 1.0}, "layers": {"l0_bg": {"color": [0.080, 0.072, 0.056], "pbr": [0.0, 0.48, 0.50, 0.0]}, "l3_m1b": {"src": "M1.B", "color": [0.42, 0.36, 0.24], "pbr": [0.78, 0.24, 0.90, 4.0]}}},
            "M17_Bow": {"shader": "layered_pbr", "textures": {}, "params": {"rgb_mode": 0, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.22, 0.18, 0.14], "pbr": [0.35, 0.38, 0.65, 4.0]}}},
        },
    }


def build_sparrow_default_manifest() -> dict[str, object]:
    return {
        "version": 1, "character": "Sparrow_Default", "linearColors": True,
        "materials": {
            "M00_Head": {"shader": "skin", "textures": {"tex_albedo": "T_Sparrow_Head_D.png", "tex_normal": "T_Sparrow_head_N.png", "tex_spec": "T_Sparrow_Head_Spec.png", "tex_rgba": "T_Sparrow_Head_RGBA.png"}, "params": {"ue_normal_flip_y": True, "normal_strength": 0.85, "base_tint": [1.0, 0.92, 0.88], "sss_color": [0.76, 0.28, 0.18], "sss_strength": 0.18, "wrap_amount": 0.20, "diffuse_exposure": 0.82, "roughness_base": 0.52, "spec_intensity": 0.38, "pore_tile": 22.0, "pore_strength": 0.40, "rim_strength": 0.01}},
            "M01_ChestAndPack": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_ChestandBag_RGB.png", "tex_normal": "T_Sparrow_ChestandBag_N.png", "tex_mask1": "T_Sparrow_ChestandBag_MASK.png", "tex_mask2": "T_Sparrow_ChestandBag_MASK2.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.05, "grime_strength": 0.10, "detail_tile": 26.0, "fuzz_core_darkness": 0.24, "fuzz_power": 2.1, "silk_sheen_color": [0.24, 0.20, 0.15], "silk_sheen_strength": 0.06, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.13, 0.11, 0.072], "pbr": [0.0, 0.82, 0.20, 2.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.095, 0.082, 0.055], "pbr": [0.0, 0.72, 0.26, 2.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.82, 0.62, 0.28], "pbr": [0.64, 0.20, 0.96, 4.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.068, 0.042, 0.028], "pbr": [0.0, 0.48, 0.50, 0.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.036, 0.036, 0.034], "pbr": [0.0, 0.90, 0.16, 1.0]},
                    "l5_m2a": {"src": "M2.A", "color": [0.82, 0.62, 0.28], "pbr": [0.64, 0.20, 0.96, 4.0]},
                },
            },
            "M02_TorsoArms": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_Torso_Arms_RGB.png", "tex_normal": "T_Sparrow_Torso_Arms_N.png", "tex_mask1": "T_Sparrow_Torso_Arms_Mask.png", "tex_roughness": "T_Sparrow_Torso_Arms_ClothRoughnessRGB.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.05, "grime_strength": 0.10, "detail_tile": 28.0, "fuzz_core_darkness": 0.24, "fuzz_power": 2.1, "silk_sheen_color": [0.24, 0.21, 0.18], "silk_sheen_strength": 0.06, "l0_sheen": 0.05, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.048, 0.050, 0.044], "pbr": [0.0, 0.90, 0.16, 1.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.080, 0.058, 0.040], "pbr": [0.0, 0.50, 0.50, 0.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.44, 0.42, 0.38], "pbr": [0.0, 0.76, 0.24, 2.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.82, 0.62, 0.28], "pbr": [0.64, 0.20, 0.96, 4.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.050, 0.052, 0.046], "pbr": [0.0, 0.90, 0.16, 1.0]},
                },
            },
            "M12_LegsandHands": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Sparrow_Legs_Hands_RGB.png", "tex_normal": "T_Sparrow_Legs_Hands_N.png", "tex_mask1": "T_Sparrow_Legs_Hands_MASK.png", "tex_mask2": "T_Sparrow_Legs_Hands_MASK2.png", "tex_roughness": "T_Sparrow_Legs_Hands_Roughness_RGB.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.06, "grime_strength": 0.12, "detail_tile": 26.0, "fuzz_core_darkness": 0.24, "fuzz_power": 2.1, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.030, 0.030, 0.030], "pbr": [0.0, 0.88, 0.18, 1.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.042, 0.040, 0.036], "pbr": [0.0, 0.86, 0.18, 2.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.065, 0.058, 0.048], "pbr": [0.0, 0.84, 0.20, 2.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.82, 0.62, 0.28], "pbr": [0.64, 0.20, 0.96, 4.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.058, 0.036, 0.024], "pbr": [0.0, 0.48, 0.50, 0.0]},
                    "l5_m2b": {"src": "M2.B", "color": [0.072, 0.044, 0.028], "pbr": [0.0, 0.56, 0.44, 0.0]},
                },
            },
            "M04_BowAndArrow": {"shader": "layered_pbr", "textures": {}, "params": {"rgb_mode": 0, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.22, 0.18, 0.14], "pbr": [0.35, 0.38, 0.65, 4.0]}}},
            "M06_Hairsheets": {"shader": "hair", "textures": {"tex_alpha": "T_Sparrow_Alfa.png", "tex_roots": "T_Sparrow_Roots.png", "tex_depth": "T_Sparrow_Depth.png", "tex_id": "T_Sparrow_ID.png", "tex_flow": "T_SparrowHair_Flow.png", "tex_occlusion": "T_Sparrow_Hairmass_occlusion.png"}, "params": {"root_color": [0.42, 0.10, 0.004], "mid_color": [0.54, 0.105, 0.010], "tip_color": [0.60, 0.105, 0.018], "hair_brightness": 1.0, "tip_curve_power": 1.0, "specular_tint": [1.0, 0.62, 0.30], "alpha_scissor": 0.33, "spec_strength": 0.26, "secondary_tint_mix": 0.78, "roughness_val": 0.44}},
            "M07_InnerEye": {"shader": "eye", "textures": {"tex_eye_albedo": "T_EyeScleraBaseColor_Example_2.png", "tex_iris_override": "T_EyeIrisBaseColor_Example_4.png"}, "params": {"iris_tint": [1.0, 1.0, 1.0], "sclera_tint": [0.9, 0.9, 0.9], "iris_brightness": 0.8, "iris_radius": 0.16, "pupil_scale": 0.36, "parallax_depth": 0.024, "cornea_roughness": 0.032, "limbus_darkening": 0.58, "eyelid_ao_min": 0.85}},
            "M08_Feather": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_Feather_D.png"}, "params": {"rgb_mode": 1, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.02}, "layers": {"l0_bg": {"color": [0.35, 0.28, 0.22], "pbr": [0.0, 0.65, 0.35, 0.0]}}},
            "M09_Arrow": {"shader": "layered_pbr", "textures": {}, "params": {"rgb_mode": 0, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.22, 0.18, 0.14], "pbr": [0.35, 0.38, 0.65, 4.0]}}},
            "M10_String": {"shader": "eyelash", "textures": {}, "params": {"lash_color": [0.0, 0.0, 0.0], "alpha_scissor": 0.05}},
            "M11_TeethAndTongue": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_TeethAndTongue_D.png", "tex_normal": "T_TeethAndTongue_N.png"}, "params": {"ue_normal_flip_y": True, "rgb_mode": 1, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.65, 0.58, 0.55], "pbr": [0.0, 0.32, 0.62, 0.0]}}},
            "M16_EyeLash": {"shader": "eyelash", "textures": {"tex_albedo": "T_Sparrow_Eyelashes_D.png"}, "params": {"lash_color": [0.03, 0.02, 0.015], "alpha_scissor": 0.35}},
        },
    }


def build_countess_swords_holster() -> dict[str, object]:
    return {
        "shader": "layered_pbr",
        "textures": {"tex_rgb": "T_Countess_Sword_Holster_RGB.png", "tex_normal": "T_Countess_Sword_holster_normals_DEMO.png", "tex_mask1": "T_Countess_Sword_Holster_Mask.png"},
        "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.72, "wear_strength": 0.42, "scratch_strength": 0.30, "detail_tile": 22.0, "weave_bump_strength": 0.0, "rim_strength": 0.04, "gem_emissive_color": [0.60, 0.018, 0.028], "gem_emissive_strength": 0.75},
        "layers": {
            "l0_bg": {"color": [0.025, 0.024, 0.028], "pbr": [0.08, 0.18, 0.70, 5.0]},
            "l1_m1r": {"src": "M1.R", "color": [0.74, 0.76, 0.80], "pbr": [0.97, 0.14, 0.90, 4.0]},
            "l2_m1g": {"src": "M1.G", "color": [0.52, 0.010, 0.018], "pbr": [0.05, 0.08, 0.92, 6.0]},
            "l3_m1b": {"src": "M1.B", "color": [0.34, 0.015, 0.026], "pbr": [0.0, 0.42, 0.54, 0.0]},
        },
    }


def build_countess_shogun_manifest() -> dict[str, object]:
    shogun_hair = {"shader": "hair", "textures": {"tex_alpha": "T_FemaleHairSet01_Opacity.png", "tex_roots": "T_FemaleHairSet01_Roots.png", "tex_depth": "T_FemaleHairSet01_Depth.png", "tex_id": "T_FemaleHairSet01_ID.png"}, "params": {"root_color": [0.015, 0.012, 0.012], "mid_color": [0.38, 0.27, 0.29], "tip_color": [0.5677, 0.4051, 0.4245], "dye_color": [0.5677, 0.4051, 0.4245], "hair_brightness": 1.0, "invert_roots": True, "use_height_dye": True, "dye_y_low": 1.48, "dye_y_high": 1.62, "dye_power": 1.0, "tip_curve_power": 1.0, "specular_tint": [0.95, 0.78, 0.78], "alpha_scissor": 0.36, "spec_strength": 0.44, "secondary_tint_mix": 0.35, "roughness_val": 0.34}}
    shogun_shoulder_skin = {
        "shader": "skin",
        "textures": {
            "tex_albedo": "T_Countess_Head_shoulders_Color_00.png",
            "tex_normal": "T_Countess_Head_shoulders_normals_DEMO.png",
        },
        "params": {
            "ue_normal_flip_y": True, "normal_strength": 0.88,
            "use_albedo_a_rough": True,
            "base_tint": [0.92, 0.90, 0.88],
            "sss_color": [0.68, 0.24, 0.20], "sss_strength": 0.14, "wrap_amount": 0.20,
            "diffuse_exposure": 0.78,
            "roughness_base": 0.48, "spec_intensity": 0.44,
            "pore_tile": 22.0, "pore_strength": 0.42,
            "rim_strength": 0.01,
        },
    }
    return {
        "version": 1, "character": "Countess_Shogun", "linearColors": True,
        "materials": {
            "M00_ShogunHeadShoulder": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_ShoGun_ShoulderHead_RGBA.png", "tex_normal": "T_Shogun_ShoulderHead_N.png", "tex_mask1": "T_ShoGun_ShoulderHead_MASK01.png", "tex_mask2": "T_ShoGun_ShoulderHead_MASK02.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.68, "wear_strength": 0.08, "grime_strength": 0.10, "detail_tile": 24.0, "silk_sheen_color": [0.24, 0.03, 0.03], "silk_sheen_strength": 0.10, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.18, 0.18, 0.19], "pbr": [0.48, 0.20, 0.88, 5.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.24, 0.018, 0.022], "pbr": [0.0, 0.56, 0.44, 3.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.84, 0.62, 0.26], "pbr": [0.66, 0.18, 0.96, 4.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.24, 0.018, 0.022], "pbr": [0.0, 0.54, 0.46, 3.0]},
                    "l4_m1a": {"src": "M1.A", "color": [0.19, 0.18, 0.18], "pbr": [0.58, 0.22, 0.90, 4.0]},
                    "l5_m2r": {"src": "M2.G", "color": [0.042, 0.040, 0.040], "pbr": [0.0, 0.48, 0.50, 0.0]},
                    "l6_m2g": {"src": "M2.B", "color": [0.84, 0.62, 0.26], "pbr": [0.66, 0.18, 0.96, 4.0]},
                },
            },
            "M01_lowerbody": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_ShoGun_Lower_RGBA.png", "tex_normal": "T_Countess_Shogun_Lower_N.png", "tex_mask1": "T_ShoGun_Lower_MASK01.png", "tex_mask2": "T_ShoGun_Lower_MASK02.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.68, "wear_strength": 0.08, "grime_strength": 0.10, "detail_tile": 26.0, "silk_sheen_color": [0.24, 0.03, 0.03], "silk_sheen_strength": 0.10, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.18, 0.18, 0.19], "pbr": [0.46, 0.18, 0.88, 5.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.84, 0.62, 0.26], "pbr": [0.66, 0.18, 0.96, 4.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.055, 0.085, 0.22], "pbr": [0.0, 0.62, 0.44, 3.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.24, 0.018, 0.022], "pbr": [0.0, 0.56, 0.45, 3.0]},
                    "l5_m2r": {"src": "M2.B", "color": [0.042, 0.040, 0.040], "pbr": [0.0, 0.44, 0.50, 0.0]},
                    "l6_m2g": {"src": "M2.G", "color": [0.17, 0.17, 0.18], "pbr": [0.42, 0.18, 0.88, 5.0]},
                },
            },
            "M02_Upperbody": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_ShoGun_Upper_RGBA.png", "tex_normal": "T_Countess_Shogun_Upper_N.png", "tex_mask1": "T_ShoGun_Upper_MASK01.png", "tex_mask2": "T_ShoGun_Upper_MASK02.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.68, "wear_strength": 0.08, "grime_strength": 0.10, "detail_tile": 26.0, "silk_sheen_color": [0.24, 0.03, 0.03], "silk_sheen_strength": 0.10, "gem_emissive_color": [0.68, 0.020, 0.022], "gem_emissive_strength": 0.65, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.22, 0.20, 0.19], "pbr": [0.42, 0.16, 0.92, 5.0]},
                    "l1_m1r": {"src": "M1.R", "color": [0.18, 0.18, 0.19], "pbr": [0.56, 0.22, 0.88, 5.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.84, 0.62, 0.26], "pbr": [0.66, 0.18, 0.96, 4.0]},
                    "l3_m1b": {"src": "M1.B", "color": [0.24, 0.018, 0.022], "pbr": [0.0, 0.56, 0.45, 3.0]},
                    "l4_m1a": {"src": "M2.B", "color": [0.055, 0.085, 0.22], "pbr": [0.0, 0.62, 0.44, 3.0]},
                    "l5_m2r": {"src": "M2.R", "color": [0.036, 0.036, 0.036], "pbr": [0.0, 0.48, 0.50, 0.0]},
                    "l6_m2g": {"src": "M2.G", "color": [0.46, 0.018, 0.020], "pbr": [0.05, 0.08, 0.90, 6.0]},
                    "l7_extra": {"src": "M2.A", "color": [0.16, 0.16, 0.17], "pbr": [0.46, 0.18, 0.88, 5.0]},
                },
            },
            "M03_Swords_holster": build_countess_swords_holster(),
            "M04_Mouth": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_TeethAndTongue_D2.png", "tex_normal": "T_TeethAndTongue_N.png"}, "params": {"ue_normal_flip_y": True, "rgb_mode": 1, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.65, 0.58, 0.55], "pbr": [0.0, 0.32, 0.62, 0.0]}}},
            "M05_Eyeballs": {"shader": "eye", "textures": {"tex_eye_albedo": "T_EyeScleraBaseColor_Example_2.png", "tex_iris_override": "T_EyeIrisBaseColor_Example_3.png"}, "params": {"iris_tint": [1.0, 1.0, 1.0], "sclera_tint": [0.9, 0.9, 0.9], "iris_brightness": 1.2, "iris_radius": 0.15, "pupil_scale": 0.38, "eye_glow_strength": 0.0, "parallax_depth": 0.026, "cornea_roughness": 0.030, "limbus_darkening": 0.60, "eyelid_ao_min": 0.85}},
            "M08_Eyelashes": {"shader": "eyelash", "textures": {"tex_albedo": "T_Universal_Eyelashes_D.png"}, "params": {"lash_color": [0.03, 0.015, 0.015], "alpha_scissor": 0.34}},
            "M09_Hair": shogun_hair,
            "M11_Eyebrows": {"shader": "hair", "textures": {"tex_alpha": "T_FemaleHairSet01_Opacity.png", "tex_roots": "T_FemaleHairSet01_Roots.png", "tex_depth": "T_FemaleHairSet01_Depth.png", "tex_id": "T_FemaleHairSet01_ID.png"}, "params": {"root_color": [0.0, 0.0, 0.0], "mid_color": [0.02, 0.02, 0.02], "tip_color": [0.045, 0.045, 0.045], "hair_brightness": 1.0, "alpha_scissor": 0.30, "spec_strength": 0.25, "roughness_val": 0.28}},
            "M12_Hair_under_back": shogun_hair,
            "M13_Hair_under_sides": shogun_hair,
            "M14_Shogun_ShoulderSkin": shogun_shoulder_skin,
            "M15_Shogun_HeadSkin": {"shader": "skin", "textures": {"tex_albedo": "T_Shogun_ShoulderHead_D.png", "tex_normal": "T_Shogun_ShoulderHead_N.png"}, "params": {"ue_normal_flip_y": True, "normal_strength": 0.85, "base_tint": [0.92, 0.90, 0.88], "sss_color": [0.68, 0.24, 0.20], "sss_strength": 0.14, "wrap_amount": 0.20, "diffuse_exposure": 0.78, "roughness_base": 0.48, "spec_intensity": 0.42, "pore_tile": 22.0, "pore_strength": 0.38, "rim_strength": 0.01}},
            "M16_WaistCloth": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_ShoGun_Lower_RGBA.png", "tex_normal": "T_Countess_Shogun_Lower_N.png", "tex_mask1": "T_ShoGun_Lower_MASK01.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.64, "wear_strength": 0.08, "grime_strength": 0.10, "detail_tile": 30.0, "silk_sheen_color": [0.24, 0.025, 0.025], "silk_sheen_strength": 0.10, "fuzz_core_darkness": 0.22, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.22, 0.018, 0.022], "pbr": [0.0, 0.56, 0.46, 3.0]},
                    "l1_m1r": {"src": "M1.B", "color": [0.14, 0.010, 0.014], "pbr": [0.0, 0.64, 0.44, 3.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.84, 0.62, 0.26], "pbr": [0.66, 0.18, 0.96, 4.0]},
                },
            },
        },
    }


def build_countess_default_manifest() -> dict[str, object]:
    vamp_hair = {"shader": "hair", "textures": {"tex_alpha": "T_FemaleHairSet01_Opacity.png", "tex_roots": "T_FemaleHairSet01_Roots.png", "tex_depth": "T_FemaleHairSet01_Depth.png", "tex_id": "T_FemaleHairSet01_ID.png"}, "params": {"root_color": [0.015, 0.015, 0.015], "mid_color": [0.025, 0.015, 0.015], "tip_color": [0.95, 0.006, 0.006], "hair_brightness": 1.0, "invert_roots": True, "use_height_dye": True, "dye_y_low": 1.49, "dye_y_high": 1.66, "dye_power": 1.5, "tip_curve_power": 1.2, "specular_tint": [1.0, 0.28, 0.16], "alpha_scissor": 0.36, "spec_strength": 0.42, "secondary_tint_mix": 0.58, "roughness_val": 0.32}}
    return {
        "version": 1, "character": "Countess_Default", "linearColors": True,
        "materials": {
            "M00_Head_shoulders": {
                "shader": "skin",
                "textures": {
                    "tex_albedo": "T_Countess_Head_shoulders_Color_00.png",
                    "tex_normal": "T_Countess_Head_shoulders_normals_DEMO.png",
                    "tex_makeup_mask": "T_Countess_Head_shoulders_Mask.png",
                },
                "params": {
                    "ue_normal_flip_y": True, "normal_strength": 0.88,
                    "use_albedo_a_rough": True,
                    "base_tint": [1.0, 0.98, 0.96],
                    "sss_color": [0.65, 0.26, 0.22], "sss_strength": 0.14, "wrap_amount": 0.20,
                    "diffuse_exposure": 0.94,
                    "roughness_base": 0.48, "spec_intensity": 0.44,
                    "pore_tile": 22.0, "pore_strength": 0.42,
                    "lipstick_color": [0.32, 0.004, 0.004], "lip_roughness": 0.18,
                    "eyeshadow_color": [0.75, 0.015, 0.015], "eyeshadow_power": 0.95,
                    "rim_strength": 0.01,
                },
            },
            "M01_Lower_body": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Countess_Lower_body_RGB.png", "tex_normal": "T_Countess_Lower_body_normals_DEMO.png", "tex_mask1": "T_Countess_Lower_body_Mask.png", "tex_mask2": "T_Countess_Lower_body_Mask1.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.68, "wear_strength": 0.06, "grime_strength": 0.10, "detail_tile": 26.0, "silk_sheen_color": [0.24, 0.02, 0.02], "silk_sheen_strength": 0.10, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.120, 0.120, 0.122], "pbr": [0.18, 0.16, 0.85, 5.0]},
                    "l1_m1r": {"src": "M1.B", "color": [0.38, 0.018, 0.020], "pbr": [0.0, 0.36, 0.58, 0.0]},
                    "l2_m1g": {"src": "M1.G", "color": [0.74, 0.68, 0.58], "pbr": [0.85, 0.18, 0.90, 4.0]},
                    "l3_m1b": {"src": "RGB.B", "color": [0.14, 0.012, 0.014], "pbr": [0.0, 0.54, 0.50, 3.0]},
                },
            },
            "M02_Upper_body": {
                "shader": "layered_pbr",
                "textures": {"tex_rgb": "T_Countess_Upper_body_RGB.png", "tex_normal": "T_Countess_Upper_body_normals_DEMO.png", "tex_mask1": "T_Countess_Upper_body_Mask.png", "tex_mask2": "T_Countess_Upper_body_Mask1.png"},
                "params": {"ue_normal_flip_y": True, "rgb_mode": 0, "ao_strength": 0.68, "wear_strength": 0.06, "grime_strength": 0.10, "detail_tile": 26.0, "silk_sheen_color": [0.24, 0.02, 0.02], "silk_sheen_strength": 0.10, "gem_emissive_color": [0.68, 0.018, 0.020], "gem_emissive_strength": 0.75, "rim_strength": 0.01},
                "layers": {
                    "l0_bg": {"color": [0.120, 0.120, 0.122], "pbr": [0.18, 0.16, 0.85, 5.0]},
                    "l1_m1r": {"src": "M1.B", "color": [0.38, 0.018, 0.020], "pbr": [0.0, 0.36, 0.58, 0.0]},
                    "l2_m1g": {"src": "M1.A", "color": [0.58, 0.012, 0.014], "pbr": [0.05, 0.06, 0.92, 6.0]},
                },
            },
            "M03_Swords_holster": build_countess_swords_holster(),
            "M04_Mouth": {"shader": "layered_pbr", "textures": {"tex_rgb": "T_TeethAndTongue_D2.png", "tex_normal": "T_TeethAndTongue_N.png"}, "params": {"ue_normal_flip_y": True, "rgb_mode": 1, "detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.65, 0.58, 0.55], "pbr": [0.0, 0.32, 0.62, 0.0]}}},
            "M05_Eyeballs": {"shader": "eye", "textures": {"tex_eye_albedo": "T_EyeScleraBaseColor_Example_2.png", "tex_iris_override": "T_EyeIrisBaseColor_Example_2.png"}, "params": {"iris_tint": [1.0, 1.0, 1.0], "sclera_tint": [0.9, 0.9, 0.9], "iris_brightness": 0.725, "iris_radius": 0.1546, "pupil_scale": 0.38, "eye_glow_color": [0.85, 0.06, 0.03], "eye_glow_strength": 0.0, "parallax_depth": 0.026, "cornea_roughness": 0.030, "limbus_darkening": 0.60, "eyelid_ao_min": 0.85}},
            "M08_Eyelashes": {"shader": "eyelash", "textures": {"tex_albedo": "T_Universal_Eyelashes_D.png"}, "params": {"lash_color": [0.03, 0.015, 0.015], "alpha_scissor": 0.34}},
            "M09_Hair": vamp_hair,
            "M10_Lace1": {"shader": "eyelash", "textures": {"tex_albedo": "T_Countess_Lace_Alpha.png"}, "params": {"lash_color": [0.001, 0.0002, 0.0], "alpha_from_rgb": True, "alpha_scissor": 0.45, "uv_tile": 3.0}},
            "M11_Eyebrows": {"shader": "hair", "textures": {"tex_alpha": "T_FemaleHairSet01_Opacity.png", "tex_roots": "T_FemaleHairSet01_Roots.png", "tex_depth": "T_FemaleHairSet01_Depth.png", "tex_id": "T_FemaleHairSet01_ID.png"}, "params": {"root_color": [0.0, 0.0, 0.0], "mid_color": [0.02, 0.02, 0.02], "tip_color": [0.045, 0.045, 0.045], "hair_brightness": 1.0, "alpha_scissor": 0.30, "spec_strength": 0.25, "roughness_val": 0.28}},
            "M13_Lace2": {"shader": "eyelash", "textures": {"tex_albedo": "T_Countess_Lace_Alpha.png"}, "params": {"lash_color": [0.001, 0.0002, 0.0], "alpha_from_rgb": True, "alpha_scissor": 0.45, "uv_tile": 3.0}},
            "M14_Hair_under_back": vamp_hair,
            "M15_Hair_under_sides": vamp_hair,
        },
    }


def build_gideon_default_manifest() -> dict[str, object]:
    # Matched to official UE4 Paragon Gideon Hero-Select render (ParagonSkinCatalog/images/gideon/default.webp).
    return {
        "version": 1, "character": "Gideon_Default", "linearColors": True,
        "materials": {
            "M00_Head_skin00": {"shader": "skin", "textures": {}, "params": {"fallback_skin_color": [0.36, 0.23, 0.16], "sss_color": [0.78, 0.20, 0.12], "sss_strength": 0.30, "wrap_amount": 0.20, "diffuse_exposure": 0.72, "roughness_base": 0.50, "spec_intensity": 0.46, "pore_tile": 24.0, "pore_strength": 0.45, "rim_strength": 0.02}},
            "M01_UpperBody_skin01": {"shader": "layered_pbr", "textures": {}, "params": {"detail_tile": 28.0, "detail_strength": 0.72, "fuzz_core_darkness": 0.26, "silk_sheen_color": [0.06, 0.09, 0.18], "silk_sheen_strength": 0.14, "rim_strength": 0.02}, "layers": {"l0_bg": {"color": [0.018, 0.028, 0.072], "pbr": [0.08, 0.58, 0.48, 2.0]}}},
            "M02_Legs_skin02": {"shader": "layered_pbr", "textures": {}, "params": {"detail_tile": 26.0, "detail_strength": 0.65, "fuzz_core_darkness": 0.18, "rim_strength": 0.02}, "layers": {"l0_bg": {"color": [0.52, 0.53, 0.55], "pbr": [0.90, 0.26, 0.88, 4.0]}}},
            "M03_LegsCloth_skin03": {"shader": "layered_pbr", "textures": {}, "params": {"detail_tile": 30.0, "detail_strength": 0.75, "fuzz_core_darkness": 0.28, "silk_sheen_color": [0.07, 0.11, 0.22], "silk_sheen_strength": 0.16, "rim_strength": 0.02}, "layers": {"l0_bg": {"color": [0.020, 0.032, 0.088], "pbr": [0.0, 0.64, 0.44, 3.0]}}},
            "M04_Rings_skin04": {"shader": "layered_pbr", "textures": {}, "params": {"detail_tile": 18.0, "detail_strength": 0.38, "weave_bump_strength": 0.0, "accent_emissive": [0.35, 0.28, 0.65], "accent_emissive_strength": 0.12, "rim_strength": 0.03}, "layers": {"l0_bg": {"color": [0.88, 0.84, 0.74], "pbr": [0.96, 0.18, 0.90, 4.0]}}},
            "M06_Arms_skin06": {"shader": "skin", "textures": {}, "params": {"fallback_skin_color": [0.36, 0.23, 0.16], "sss_color": [0.78, 0.20, 0.12], "sss_strength": 0.28, "wrap_amount": 0.20, "diffuse_exposure": 0.72, "roughness_base": 0.52, "spec_intensity": 0.44, "pore_tile": 24.0, "pore_strength": 0.40, "rim_strength": 0.02}},
            "M07_Beard_skin07": {"shader": "hair", "textures": {}, "params": {"root_color": [0.025, 0.018, 0.015], "mid_color": [0.058, 0.044, 0.036], "tip_color": [0.12, 0.095, 0.08], "hair_brightness": 1.0, "spec_strength": 0.42, "roughness_val": 0.46}},
            "M08_TeethAndTongue_skin08": {"shader": "layered_pbr", "textures": {}, "params": {"detail_strength": 0.0, "weave_bump_strength": 0.0, "rim_strength": 0.0}, "layers": {"l0_bg": {"color": [0.55, 0.46, 0.44], "pbr": [0.0, 0.36, 0.58, 0.0]}}},
            "M09_Eyelash_skin09": {"shader": "eyelash", "textures": {}, "params": {"lash_color": [0.03, 0.022, 0.018], "alpha_scissor": 0.34}},
            "M13_Eye_skin13": {"shader": "eye", "textures": {}, "params": {"iris_tint": [0.28, 0.42, 0.58], "sclera_tint": [0.78, 0.75, 0.72], "iris_brightness": 0.90, "iris_radius": 0.17, "pupil_scale": 0.38, "parallax_depth": 0.024, "cornea_roughness": 0.035, "limbus_darkening": 0.65}},
        },
    }


CHARACTER_JOBS = {
    "_shared": (SHARED_DETAIL_TEXTURES, None),
    "sparrow_rogue": (SPARROW_ROGUE_TEXTURES, build_sparrow_rogue_manifest),
    "countess_shogun": (COUNTESS_SHOGUN_TEXTURES, build_countess_shogun_manifest),
    "countess_default": (COUNTESS_DEFAULT_TEXTURES, build_countess_default_manifest),
    "sparrow_default": (SPARROW_DEFAULT_TEXTURES, build_sparrow_default_manifest),
    "gideon_default": ({}, build_gideon_default_manifest),
}


def _apply_ue5_baked_albedo(out_dir: Path, section_name: str, spec: dict[str, object]) -> bool:
    baked_name = f"UE5_BC_{section_name}.png"
    if not (out_dir / baked_name).exists():
        return False
    shader = spec.get("shader")
    textures = spec.setdefault("textures", {})
    params = spec.setdefault("params", {})
    if isinstance(textures, dict) and isinstance(params, dict):
        if shader == "layered_pbr":
            textures["tex_rgb"] = baked_name
            params["rgb_mode"] = 1
            params["fuzz_core_darkness"] = 0.0
            params["albedo_gain"] = 1.0
            return True
        if shader == "skin":
            textures["tex_albedo"] = baked_name
            params["base_tint"] = [1.0, 1.0, 1.0]
            params["apply_makeup_albedo"] = False
            return True
    return False


def run_job(cid: str, force: bool) -> None:
    tex_map, manifest_fn = CHARACTER_JOBS[cid]
    out_dir = TEX_OUT_ROOT / cid
    out_dir.mkdir(parents=True, exist_ok=True)
    extracted = 0
    skipped = 0
    extracted_files: list[str] = []
    for name, rel in tex_map.items():
        fname = f"{name}.png"
        dst = out_dir / fname
        if dst.exists() and not force:
            skipped += 1
            continue
        src = rel if isinstance(rel, Path) else (PARAGON_ROOT / rel)
        if not src.exists():
            raise FileNotFoundError(f"[{cid}] Missing UE texture uasset: {src}")
        png = extract_fullres_png(src)
        w, h, bd, ct = parse_png_ihdr(png)
        dst.write_bytes(png)
        print(f"[{cid}] EXTRACTED {fname} {w}x{h} bd={bd} ct={ct} ({len(png):,} B)")
        extracted += 1
        if bd == 8:
            extracted_files.append(fname)
    if extracted_files:
        (out_dir / ".needs_swap_rb").write_text("\n".join(extracted_files) + "\n", encoding="utf-8")
    if manifest_fn is not None:
        manifest = manifest_fn()
        baked_count = 0
        mats = manifest.get("materials")
        if isinstance(mats, dict):
            for sec_name, spec in mats.items():
                if isinstance(spec, dict) and _apply_ue5_baked_albedo(out_dir, sec_name, spec):
                    baked_count += 1
        manifest_path = out_dir / "materials.json"
        manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        print(f"DONE [{cid}] extracted={extracted} skipped={skipped} ue5_baked={baked_count} manifest={manifest_path}")
    else:
        print(f"DONE [{cid}] extracted={extracted} skipped={skipped} (shared detail maps)")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--character", default="all")
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()

    keys = list(CHARACTER_JOBS.keys()) if args.character == "all" else [args.character]
    for cid in keys:
        if cid not in CHARACTER_JOBS:
            raise SystemExit(f"Unknown character: {cid}")
        run_job(cid, args.force)


if __name__ == "__main__":
    main()

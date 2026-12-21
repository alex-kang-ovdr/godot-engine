#include "register_types.h"

#include "ball_sim_types.h"
#include "ball_simulator_component_3d.h"
#include "simulation_ball.h"

#include "core/object/class_db.h"

void initialize_ball_simulator_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}

	GDREGISTER_CLASS(BallSimParams);
	GDREGISTER_CLASS(BallSnapshot);
	GDREGISTER_CLASS(BallBounce);
	GDREGISTER_CLASS(BallSimTargetResult);
	GDREGISTER_CLASS(BallSimulatorComponent3D);
	GDREGISTER_CLASS(SimulationBall);
}

void uninitialize_ball_simulator_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
}

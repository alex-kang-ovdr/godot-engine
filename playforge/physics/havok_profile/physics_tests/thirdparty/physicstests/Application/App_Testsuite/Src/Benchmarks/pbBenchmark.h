

#ifndef _PB_BENCHMARK_
#define _PB_BENCHMARK_


#include <Physics/pbWorld.h>
#include <Physics/pbHull.h>

#include <fw.h>


class pbBenchmark
{
public:
	// Destroy the benchmark
	virtual ~pbBenchmark( void );

	// Get name of the current benchmark
	virtual const char* getName( void ) const = 0;

	// Get the desired frame count used in the profile mode 
	virtual int getFrameCount( void ) const = 0;

	// Step the simulation forward in time
	virtual void step( float dt );

	// Render the current state
	virtual void draw( float dt ) const;

	// Optional hook invoked when the user triggers an interactive charge blast (RMB / touch)
	virtual unsigned int onUserExplosion( float cx, float cy, float cz, float radius, float strength, float upward )
	{
		(void)cx; (void)cy; (void)cz; (void)radius; (void)strength; (void)upward;
		return 0u;
	}


protected:
	// Construct the benchmark in the provided world
	pbBenchmark( pbWorld* pWorld );

	pbWorld* mpWorld;
	std::vector<pbParticleSystem*> mParticleSystems;
	std::vector<pbBody*> mBodies;

    float randFloat(float min,float max){
        return ((float)rand()/RAND_MAX)* (max-min) +min;
    }



	
};





#endif
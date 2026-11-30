//-----------------------------
// Benchmark framework ReadMe
// Last update: 03/12/2012
//-----------------------------

//-----------------------------
// Compilation
//-----------------------------

In order to compile the benchmark you first need to retrive and compile 
Havok Physics from the branch "Development\2013_1\2013_1_NewPhysics" 
using Visual Studion 2010 (debug DLL and Release DLL). 

Additionally you will need PhysX-3.2 which is not currently in the repository. It can be 
obtained through the nVidia registered developers network. It should be placed in the  
externals folder with the name "PhysX-3_2"

PhysX 2.8.4 can be found in the repositories under "thirdparty\redists". This should be placed
in the externals directory with the name "PhysX-2_8_4". Alternatively this can be obtained from
the nVidia registered developers network. This however has a different directory structure than
the one in the repositories.

To use the plotting capabilities of the framework you need to have gnuplot installed and in
your path. It can be optained from http://www.gnuplot.info/



//-----------------------------
// Controls
//-----------------------------

The benchmark compares four physic engines:

- Havok (Current Phyisics)
- Havok (New Physics)
- nVidia PhysX 2.8.4
- nVidia PhysX 3.2
- Bullet (Open Source)
- PhysicFX (Sony internal development for PS3)


You can switch between the engines using F1 - F6. Additionally you can enable
multi-threading (if available) by pressing  1 - 5. Adding more is simply a matter of binding the keys.
The current implementation supports up  to five threads. However the number of threads is limited to the 
number of cores on the machine.

In order to control the camera press and hold the ALT key and move the camera with the mouse. You 
can use the mouse wheel to zoom into and out of the scene.

If you want to investigate a scene further you can press P to pause the simulation.
Pressing SPACE when the benchmark is paused will step the simulation forward one 
frame. You can press P again to unpause the simulation and R to reset it.

The benchmark application implements different benchmarks. The UP and DOWN keys
toggle through the different scenes. The LEFT and RIGHT keys skips 10 benchmarks forwards
or backwards. Alternatively you can press and hold the CTRL key and then enter the number 
of the benchmark you want to skip to.

//------------------------
// Generating benchmark data
//------------------------
You can enable a special profiling mode (press F10) where each demo is run for a specified 
number of frames for each engine. The timings are written to into a new file (it adds an integer number to
the filename) in the 
"Benchmark_Singlethreaded_data" or "Benchmark_Multithreaded_data_<number of threads>" directory, 
according to the test beeing run. When in this profiling mode all the tests and engines are cycled through. 
When a full run through all tests have finished, the number of threads is changed and the profiling
starts over. Currently the profling mode alternates between 1,2 and 4 threads. This is easily changed
in the "onUpdate" function in the main file. Pressing F10 a second time will disable the profling mode. 

N.B. Keep in mind that an unfinished file of timings will be left when you disable profling mode. 
This needs to be deleted before trying to plot graphs.

//------------------------
// Plotting
//------------------------
Note: The plotting was added incrementally as small fixes and has as a result become rather
cumbersome to work with. Often to change things an entirely new profling run needs to be
run. It would be prefereble to rewrite the profiling and plotting function to facilltate
easier changes in the benchmarking and plotting.


If you have gnuplot installed you can press F11 or F12 to compile the data located in 
the Benchmark_Singlethreaded_data or Benchmark_Multithreaded_data directory into graphs. 
When pressing F11 a small gnupplot script is created for each test. Opening these scripts 
with gnu plot presents an interactive graph. You can navigate up and down through the graphs 
using "j" and "k". Pressing F12 will generate a graph in a png file for each test. The 
graphs will be located in the directories Benchmark_Singlethreaded or 
Benchmark_Multithreaded_<number of threads>. 

For both profiling and graphing, the number of threads to use is chosen from the current 
setting in the framework. Thus, if the number of threads is set to 2 or more and you press F10 
profiling will start in multithreaded mode. Otherwise it will start in singlethreaded.
Note that this means that it is not possible to graph results for 4 threads on a machine with
only two cores, since the framework will not let you select 4 threads.

If you want to add or remove engines from the plot, there are several ways of doing it. The best way to
do it is to rearrange the pbWorldType enum type such that any unwanted world appears after PB_WORLD_COUNT,
and run the profiling. This way there won't be generated any timings and thus no graphs for the world types 
moved to the end. Alternatively, the plotting function takes as an argument the number of engines to plot. 
Thus you can limit the number of engines in the graphs by decreasing this argument without having to
run the profiling again. However engines can only be removed from the end of the engine list.

In the App_testsuite directory is a file called ranges. This file contains a number for each test. 
This number represents the maximum value needed on the graph for the corresponding test. The reason this
migth be needed is that otherwise a very slow engine might dominate the graph and make the other 
engines indistinguishable on the graph. 



//-----------------------------
// Setting up tests
//-----------------------------
Setting up a test works much like setting up a demo in the havok demo framework. For a simple example,
look in the  test "pbFallingBox.cpp" 

A test has to implement the class pbBenchmark. Here every thing is set up in the constructor. To create an
physical object in the world, you first need to define its shape. There is a collection of shape types all
extending the pbShape. In the "pbFallingBox" test you can see how a simple box shape is created. Note that,
along with dimensions a shape always need to be given a color.

Next the actual object will be created. For this, like in havok, a construction struct is used. This is of the 
type "pbBodyDesc". This struct needs at least a shape. If it is given a mass of 0, the object will become static.
Otherwise it will be a dynamic body. The body desctription can also be given additional parameters like position,
orientation and velocity.

Now to create the body simply call mpWorld->createBody(<bodyDesc>). This creates the body and returns a pointer to
a "pbBody". "pbBody" is a wrapper that countains information about the body along with some engine specific things. 
Each engine has its own implementation of this type.

Lastly the pbBody pointer returned has to be added to the vector mBodies. This ensures that the body is drawn at each
step of the simulation.

Other Member Functions:
In addition to setting up the test in the constructor, the "pbBenchmark" class has an additional number of functions 
that needs to be implemented. They are briefly listed here.

getName:
This simply needs to return a string with the name of the test. Be aware that this name will among other things be used
as the file name of the graphs related to this test. Thus it is important not to use characters that are illegal in
file names. Additionally each name needs to be unique for the frontend to work properly

getFrameCount:
The number returned by this function is the number of frames run, when profling

create:
This is a static function that returns a pointer to a newly created instance of the test. 

Additionally you can optionally implement the step and draw functions if you want any special behavior
for the test. These functions as their names suggest simply step the physics and draws the scene respectivly.
However you should be sure to call the step and the draw function implemented in "pbBenchmark". For examples of 
how these could be used you can look at any of the raycast tests.


Adding a test to the framework:
To add a test to the framework you need to add an entrie in the "gBenchmarkEntries" array in
the main file. An entry consists of a string and the create function of the benchmark you wish to add.
The string is not curently used for anything.


//-----------------------------
// Implementation
//-----------------------------

The solution contains two projects:

- Lib_Framework
- App_Testsuite

The framework is simply a GLUT like wrapper, but more tailored towards physic 
simulation. It basically creates a window and wraps the Windows message callback. 
It also offers some basic timing and rendering functions. See fw.h for an example
of the typical usage of the framework.

The testsuite implements a very thin wrapper around the five tested physic engines.
Additionally some very basic math types and operations are provided. The abstract
interface can be found in pbWorld.h. If a physic engine doesn't provide convex
hull generation you can use the public domain StanHull generator which can be 
found in pbHull.h.

In order to add a new benchmark you simply need to derive from pbBenchmark and 
then initialize the new scene in the constructor. Additonally you need to provide
a factory function that just creates an instance of the demo (new). Finally give
the demo a name and a maximum frame count used in the profile mode. A good 
introductional example can be found in pbFallingBox which creates a simple 
falling box. Once the new benchmark is implemented you need to include it in 
the Main.cpp file and add it to the registered gBenchmarkEntries[] array.

If you first look at the benchmark framework you just need to look into the fw.h 
and pbWorld.h files to get an idea of the functions and classes you are mostly
working with. Then look into pbBenchmark.h and e.g. pbBasicBenchmark1.h how you 
create your own benchmarks. Finally look into Main.cpp to see how new benchmarks 
are registered and to understand the overall flow of the application.








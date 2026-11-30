//-----------------------------------------------------------------------------
//  Environment.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#ifdef GL_DECLARATION
#  undef GL_DECLARATION
#endif

#define GL_DECLARATION
#include "Graphic/Environment.hpp"

#include <string>
#include <sstream>

#include <assert.h>



void GFXStartup( HWND hWnd )
	{
	// Setup OpenGL
	static PIXELFORMATDESCRIPTOR pfd = 
		{
		sizeof( PIXELFORMATDESCRIPTOR ),								// size of structure
		1,																// default version
		PFD_DRAW_TO_WINDOW |											// window drawing support
		PFD_SUPPORT_OPENGL |											// OpenGL support
		PFD_DOUBLEBUFFER,												// double buffering support
		PFD_TYPE_RGBA,													// RGBA color mode
		32,																// bit color mode
		0, 0, 0, 0, 0, 0,												// ignore color bits, non-palletized mode
		8,																// No alpha buffer
		0,																// ignore shift bit
		0,																// no accumulation buffer
		0, 0, 0, 0,														// ignore accumulation bits
		24,																// 24 bit z-buffer size
		8,																// 8 bit stencil buffer
		0,																// no auxiliary buffer
		PFD_MAIN_PLANE,													// main drawing plane
		0,																// reserved
		0, 0, 0															// layer masks ignored
		};														

	// Device context 
	HDC hDC = GetDC( hWnd );
	assert( hDC != NULL && "Invalid device context" );

	int nPixelFormat = ChoosePixelFormat( hDC, &pfd );
	assert( nPixelFormat > 0 && "Invalid pixel format" );

	SetPixelFormat( hDC, nPixelFormat, &pfd );

	HGLRC hRC = wglCreateContext( hDC );
	assert( hRC != NULL && "Invalid rendering context" );

	wglMakeCurrent( hDC, hRC ); 

	// Setup entry points
	int version = GetOpenGLVersion();

	// Version 1.2 entry points
	if ( version >= Ver_12 )
		{
		glBlendColor                = (PFNGLBLENDCOLORPROC)GetOpenGLProcAddress( "glBlendColor" );
		glBlendEquation             = (PFNGLBLENDEQUATIONPROC)GetOpenGLProcAddress( "glBlendEquation" );
		glDrawRangeElements         = (PFNGLDRAWRANGEELEMENTSPROC)GetOpenGLProcAddress( "glDrawRangeElements" );
		glColorTable                = (PFNGLCOLORTABLEPROC)GetOpenGLProcAddress( "glColorTable" );
		glColorTableParameterfv     = (PFNGLCOLORTABLEPARAMETERFVPROC)GetOpenGLProcAddress( "glColorTableParameterfv" );
		glColorTableParameteriv     = (PFNGLCOLORTABLEPARAMETERIVPROC)GetOpenGLProcAddress( "glColorTableParameteriv" );
		glCopyColorTable            = (PFNGLCOPYCOLORTABLEPROC)GetOpenGLProcAddress( "glCopyColorTable" );
		glGetColorTable             = (PFNGLGETCOLORTABLEPROC)GetOpenGLProcAddress( "glGetColorTable" );
		glGetColorTableParameterfv  = (PFNGLGETCOLORTABLEPARAMETERFVPROC)GetOpenGLProcAddress( "glGetColorTableParameterfv" );
		glGetColorTableParameteriv  = (PFNGLGETCOLORTABLEPARAMETERIVPROC)GetOpenGLProcAddress( "glGetColorTableParameteriv" );
		glColorSubTable             = (PFNGLCOLORSUBTABLEPROC)GetOpenGLProcAddress( "glColorSubTable" );
		glCopyColorSubTable         = (PFNGLCOPYCOLORSUBTABLEPROC)GetOpenGLProcAddress( "glCopyColorSubTable" );
		glConvolutionFilter1D       = (PFNGLCONVOLUTIONFILTER1DPROC)GetOpenGLProcAddress( "glConvolutionFilter1D" );
		glConvolutionFilter2D       = (PFNGLCONVOLUTIONFILTER2DPROC)GetOpenGLProcAddress( "glConvolutionFilter2D" );
		glConvolutionParameterf     = (PFNGLCONVOLUTIONPARAMETERFPROC)GetOpenGLProcAddress( "glConvolutionParameterf" );
		glConvolutionParameterfv    = (PFNGLCONVOLUTIONPARAMETERFVPROC)GetOpenGLProcAddress( "glConvolutionParameterfv" );
		glConvolutionParameteri     = (PFNGLCONVOLUTIONPARAMETERIPROC)GetOpenGLProcAddress( "glConvolutionParameteri" );
		glConvolutionParameteriv    = (PFNGLCONVOLUTIONPARAMETERIVPROC)GetOpenGLProcAddress( "glConvolutionParameteriv" );
		glCopyConvolutionFilter1D   = (PFNGLCOPYCONVOLUTIONFILTER1DPROC)GetOpenGLProcAddress( "glCopyConvolutionFilter1D" );
		glCopyConvolutionFilter2D   = (PFNGLCOPYCONVOLUTIONFILTER2DPROC)GetOpenGLProcAddress( "glCopyConvolutionFilter2D" );
		glGetConvolutionFilter      = (PFNGLGETCONVOLUTIONFILTERPROC)GetOpenGLProcAddress( "glGetConvolutionFilter" );
		glGetConvolutionParameterfv = (PFNGLGETCONVOLUTIONPARAMETERFVPROC)GetOpenGLProcAddress( "glGetConvolutionParameterfv" );
		glGetConvolutionParameteriv = (PFNGLGETCONVOLUTIONPARAMETERIVPROC)GetOpenGLProcAddress( "glGetConvolutionParameteriv" );
		glGetSeparableFilter        = (PFNGLGETSEPARABLEFILTERPROC)GetOpenGLProcAddress( "glGetSeparableFilter" );
		glSeparableFilter2D         = (PFNGLSEPARABLEFILTER2DPROC)GetOpenGLProcAddress( "glSeparableFilter2D" );
		glGetHistogram              = (PFNGLGETHISTOGRAMPROC)GetOpenGLProcAddress( "glGetHistogram" );
		glGetHistogramParameterfv   = (PFNGLGETHISTOGRAMPARAMETERFVPROC)GetOpenGLProcAddress( "glGetHistogramParameterfv" );
		glGetHistogramParameteriv   = (PFNGLGETHISTOGRAMPARAMETERIVPROC)GetOpenGLProcAddress( "glGetHistogramParameteriv" );
		glGetMinmax                 = (PFNGLGETMINMAXPROC)GetOpenGLProcAddress( "glGetMinmax" );
		glGetMinmaxParameterfv      = (PFNGLGETMINMAXPARAMETERFVPROC)GetOpenGLProcAddress( "glGetMinmaxParameterfv" );
		glGetMinmaxParameteriv      = (PFNGLGETMINMAXPARAMETERIVPROC)GetOpenGLProcAddress( "glGetMinmaxParameteriv" );
		glHistogram                 = (PFNGLHISTOGRAMPROC)GetOpenGLProcAddress( "glHistogram" );
		glMinmax                    = (PFNGLMINMAXPROC)GetOpenGLProcAddress( "glMinmax" );
		glResetHistogram            = (PFNGLRESETHISTOGRAMPROC)GetOpenGLProcAddress( "glResetHistogram" );
		glResetMinmax               = (PFNGLRESETMINMAXPROC)GetOpenGLProcAddress( "glResetMinmax" );
		glTexImage3D                = (PFNGLTEXIMAGE3DPROC)GetOpenGLProcAddress( "glTexImage3D" );
		glTexSubImage3D             = (PFNGLTEXSUBIMAGE3DPROC)GetOpenGLProcAddress( "glTexSubImage3D" );
		glCopyTexSubImage3D         = (PFNGLCOPYTEXSUBIMAGE3DPROC)GetOpenGLProcAddress( "glCopyTexSubImage3D" );
		}

	// Version 1.3 entry points
	if ( version >= Ver_13 )
		{
		glActiveTexture             = (PFNGLACTIVETEXTUREPROC)GetOpenGLProcAddress( "glActiveTexture" );
		glClientActiveTexture       = (PFNGLCLIENTACTIVETEXTUREPROC)GetOpenGLProcAddress( "glClientActiveTexture" );
		glMultiTexCoord1d           = (PFNGLMULTITEXCOORD1DPROC)GetOpenGLProcAddress( "glMultiTexCoord1d" );
		glMultiTexCoord1dv          = (PFNGLMULTITEXCOORD1DVPROC)GetOpenGLProcAddress( "glMultiTexCoord1dv" );
		glMultiTexCoord1f           = (PFNGLMULTITEXCOORD1FPROC)GetOpenGLProcAddress( "glMultiTexCoord1f" );
		glMultiTexCoord1fv          = (PFNGLMULTITEXCOORD1FVPROC)GetOpenGLProcAddress( "glMultiTexCoord1fv" );
		glMultiTexCoord1i           = (PFNGLMULTITEXCOORD1IPROC)GetOpenGLProcAddress( "glMultiTexCoord1i" );
		glMultiTexCoord1iv          = (PFNGLMULTITEXCOORD1IVPROC)GetOpenGLProcAddress( "glMultiTexCoord1iv" );
		glMultiTexCoord1s           = (PFNGLMULTITEXCOORD1SPROC)GetOpenGLProcAddress( "glMultiTexCoord1s" );
		glMultiTexCoord1sv          = (PFNGLMULTITEXCOORD1SVPROC)GetOpenGLProcAddress( "glMultiTexCoord1sv" );
		glMultiTexCoord2d           = (PFNGLMULTITEXCOORD2DPROC)GetOpenGLProcAddress( "glMultiTexCoord2d" );
		glMultiTexCoord2dv          = (PFNGLMULTITEXCOORD2DVPROC)GetOpenGLProcAddress( "glMultiTexCoord2dv" );
		glMultiTexCoord2f           = (PFNGLMULTITEXCOORD2FPROC)GetOpenGLProcAddress( "glMultiTexCoord2f" );
		glMultiTexCoord2fv          = (PFNGLMULTITEXCOORD2FVPROC)GetOpenGLProcAddress( "glMultiTexCoord2fv" );
		glMultiTexCoord2i           = (PFNGLMULTITEXCOORD2IPROC)GetOpenGLProcAddress( "glMultiTexCoord2i" );
		glMultiTexCoord2iv          = (PFNGLMULTITEXCOORD2IVPROC)GetOpenGLProcAddress( "glMultiTexCoord2iv" );
		glMultiTexCoord2s           = (PFNGLMULTITEXCOORD2SPROC)GetOpenGLProcAddress( "glMultiTexCoord2s" );
		glMultiTexCoord2sv          = (PFNGLMULTITEXCOORD2SVPROC)GetOpenGLProcAddress( "glMultiTexCoord2sv" );
		glMultiTexCoord3d           = (PFNGLMULTITEXCOORD3DPROC)GetOpenGLProcAddress( "glMultiTexCoord3d" );
		glMultiTexCoord3dv          = (PFNGLMULTITEXCOORD3DVPROC)GetOpenGLProcAddress( "glMultiTexCoord3dv" );
		glMultiTexCoord3f           = (PFNGLMULTITEXCOORD3FPROC)GetOpenGLProcAddress( "glMultiTexCoord3f" );
		glMultiTexCoord3fv          = (PFNGLMULTITEXCOORD3FVPROC)GetOpenGLProcAddress( "glMultiTexCoord3fv" );
		glMultiTexCoord3i           = (PFNGLMULTITEXCOORD3IPROC)GetOpenGLProcAddress( "glMultiTexCoord3i" );
		glMultiTexCoord3iv          = (PFNGLMULTITEXCOORD3IVPROC)GetOpenGLProcAddress( "glMultiTexCoord3iv" );
		glMultiTexCoord3s           = (PFNGLMULTITEXCOORD3SPROC)GetOpenGLProcAddress( "glMultiTexCoord3s" );
		glMultiTexCoord3sv          = (PFNGLMULTITEXCOORD3SVPROC)GetOpenGLProcAddress( "glMultiTexCoord3sv" );
		glMultiTexCoord4d           = (PFNGLMULTITEXCOORD4DPROC)GetOpenGLProcAddress( "glMultiTexCoord4d" );
		glMultiTexCoord4dv          = (PFNGLMULTITEXCOORD4DVPROC)GetOpenGLProcAddress( "glMultiTexCoord4dv" );
		glMultiTexCoord4f           = (PFNGLMULTITEXCOORD4FPROC)GetOpenGLProcAddress( "glMultiTexCoord4f" );
		glMultiTexCoord4fv          = (PFNGLMULTITEXCOORD4FVPROC)GetOpenGLProcAddress( "glMultiTexCoord4fv" );
		glMultiTexCoord4i           = (PFNGLMULTITEXCOORD4IPROC)GetOpenGLProcAddress( "glMultiTexCoord4i" );
		glMultiTexCoord4iv          = (PFNGLMULTITEXCOORD4IVPROC)GetOpenGLProcAddress( "glMultiTexCoord4iv" );
		glMultiTexCoord4s           = (PFNGLMULTITEXCOORD4SPROC)GetOpenGLProcAddress( "glMultiTexCoord4s" );
		glMultiTexCoord4sv          = (PFNGLMULTITEXCOORD4SVPROC)GetOpenGLProcAddress( "glMultiTexCoord4sv" );
		glLoadTransposeMatrixf      = (PFNGLLOADTRANSPOSEMATRIXFPROC)GetOpenGLProcAddress( "glLoadTransposeMatrixf" );
		glLoadTransposeMatrixd      = (PFNGLLOADTRANSPOSEMATRIXDPROC)GetOpenGLProcAddress( "glLoadTransposeMatrixd" );
		glMultTransposeMatrixf      = (PFNGLMULTTRANSPOSEMATRIXFPROC)GetOpenGLProcAddress( "glMultTransposeMatrixf" );
		glMultTransposeMatrixd      = (PFNGLMULTTRANSPOSEMATRIXDPROC)GetOpenGLProcAddress( "glMultTransposeMatrixd" );
		glSampleCoverage            = (PFNGLSAMPLECOVERAGEPROC)GetOpenGLProcAddress( "glSampleCoverage" );
		glCompressedTexImage3D      = (PFNGLCOMPRESSEDTEXIMAGE3DPROC)GetOpenGLProcAddress( "glCompressedTexImage3D" );
		glCompressedTexImage2D      = (PFNGLCOMPRESSEDTEXIMAGE2DPROC)GetOpenGLProcAddress( "glCompressedTexImage2D" );
		glCompressedTexImage1D      = (PFNGLCOMPRESSEDTEXIMAGE1DPROC)GetOpenGLProcAddress( "glCompressedTexImage1D" );
		glCompressedTexSubImage3D   = (PFNGLCOMPRESSEDTEXSUBIMAGE3DPROC)GetOpenGLProcAddress( "glCompressedTexSubImage3D" );
		glCompressedTexSubImage2D   = (PFNGLCOMPRESSEDTEXSUBIMAGE2DPROC)GetOpenGLProcAddress( "glCompressedTexSubImage2D" );
		glCompressedTexSubImage1D   = (PFNGLCOMPRESSEDTEXSUBIMAGE1DPROC)GetOpenGLProcAddress( "glCompressedTexSubImage1D" );
		glGetCompressedTexImage     = (PFNGLGETCOMPRESSEDTEXIMAGEPROC)GetOpenGLProcAddress( "glGetCompressedTexImage" );
		}

	// Version 1.4 entry points
	if ( version >= Ver_14 )
		{
		glBlendFuncSeparate         = (PFNGLBLENDFUNCSEPARATEPROC)GetOpenGLProcAddress( "glBlendFuncSeparate" );
		glFogCoordf                 = (PFNGLFOGCOORDFPROC)GetOpenGLProcAddress( "glFogCoordf" );
		glFogCoordfv                = (PFNGLFOGCOORDFVPROC)GetOpenGLProcAddress( "glFogCoordfv" );
		glFogCoordd                 = (PFNGLFOGCOORDDPROC)GetOpenGLProcAddress( "glFogCoordd" );
		glFogCoorddv                = (PFNGLFOGCOORDDVPROC)GetOpenGLProcAddress( "glFogCoorddv" );
		glFogCoordPointer           = (PFNGLFOGCOORDPOINTERPROC)GetOpenGLProcAddress( "glFogCoordPointer" );
		glMultiDrawArrays           = (PFNGLMULTIDRAWARRAYSPROC)GetOpenGLProcAddress( "glMultiDrawArrays" );
		glMultiDrawElements         = (PFNGLMULTIDRAWELEMENTSPROC)GetOpenGLProcAddress( "glMultiDrawElements" );
		glPointParameterf           = (PFNGLPOINTPARAMETERFPROC)GetOpenGLProcAddress( "glPointParameterf" );
		glPointParameterfv          = (PFNGLPOINTPARAMETERFVPROC)GetOpenGLProcAddress( "glPointParameterfv" );
		glPointParameteri           = (PFNGLPOINTPARAMETERIPROC)GetOpenGLProcAddress( "glPointParameteri" );
		glPointParameteriv          = (PFNGLPOINTPARAMETERIVPROC)GetOpenGLProcAddress( "glPointParameteriv" );
		glSecondaryColor3b          = (PFNGLSECONDARYCOLOR3BPROC)GetOpenGLProcAddress( "glSecondaryColor3b" );
		glSecondaryColor3bv         = (PFNGLSECONDARYCOLOR3BVPROC)GetOpenGLProcAddress( "glSecondaryColor3bv" );
		glSecondaryColor3d          = (PFNGLSECONDARYCOLOR3DPROC)GetOpenGLProcAddress( "glSecondaryColor3d" );
		glSecondaryColor3dv         = (PFNGLSECONDARYCOLOR3DVPROC)GetOpenGLProcAddress( "glSecondaryColor3dv" );
		glSecondaryColor3f          = (PFNGLSECONDARYCOLOR3FPROC)GetOpenGLProcAddress( "glSecondaryColor3f" );
		glSecondaryColor3fv         = (PFNGLSECONDARYCOLOR3FVPROC)GetOpenGLProcAddress( "glSecondaryColor3fv" );
		glSecondaryColor3i          = (PFNGLSECONDARYCOLOR3IPROC)GetOpenGLProcAddress( "glSecondaryColor3i" );
		glSecondaryColor3iv         = (PFNGLSECONDARYCOLOR3IVPROC)GetOpenGLProcAddress( "glSecondaryColor3iv" );
		glSecondaryColor3s          = (PFNGLSECONDARYCOLOR3SPROC)GetOpenGLProcAddress( "glSecondaryColor3s" );
		glSecondaryColor3sv         = (PFNGLSECONDARYCOLOR3SVPROC)GetOpenGLProcAddress( "glSecondaryColor3sv" );
		glSecondaryColor3ub         = (PFNGLSECONDARYCOLOR3UBPROC)GetOpenGLProcAddress( "glSecondaryColor3ub" );
		glSecondaryColor3ubv        = (PFNGLSECONDARYCOLOR3UBVPROC)GetOpenGLProcAddress( "glSecondaryColor3ubv" );
		glSecondaryColor3ui         = (PFNGLSECONDARYCOLOR3UIPROC)GetOpenGLProcAddress( "glSecondaryColor3ui" );
		glSecondaryColor3uiv        = (PFNGLSECONDARYCOLOR3UIVPROC)GetOpenGLProcAddress( "glSecondaryColor3uiv" );
		glSecondaryColor3us         = (PFNGLSECONDARYCOLOR3USPROC)GetOpenGLProcAddress( "glSecondaryColor3us" );
		glSecondaryColor3usv        = (PFNGLSECONDARYCOLOR3USVPROC)GetOpenGLProcAddress( "glSecondaryColor3usv" );
		glSecondaryColorPointer     = (PFNGLSECONDARYCOLORPOINTERPROC)GetOpenGLProcAddress( "glSecondaryColorPointer" );
		glWindowPos2d               = (PFNGLWINDOWPOS2DPROC)GetOpenGLProcAddress( "glWindowPos2d" );
		glWindowPos2dv              = (PFNGLWINDOWPOS2DVPROC)GetOpenGLProcAddress( "glWindowPos2dv" );
		glWindowPos2f               = (PFNGLWINDOWPOS2FPROC)GetOpenGLProcAddress( "glWindowPos2f" );
		glWindowPos2fv              = (PFNGLWINDOWPOS2FVPROC)GetOpenGLProcAddress( "glWindowPos2fv" );
		glWindowPos2i               = (PFNGLWINDOWPOS2IPROC)GetOpenGLProcAddress( "glWindowPos2i" );
		glWindowPos2iv              = (PFNGLWINDOWPOS2IVPROC)GetOpenGLProcAddress( "glWindowPos2iv" );
		glWindowPos2s               = (PFNGLWINDOWPOS2SPROC)GetOpenGLProcAddress( "glWindowPos2s" );
		glWindowPos2sv              = (PFNGLWINDOWPOS2SVPROC)GetOpenGLProcAddress( "glWindowPos2sv" );
		glWindowPos3d               = (PFNGLWINDOWPOS3DPROC)GetOpenGLProcAddress( "glWindowPos3d" );
		glWindowPos3dv              = (PFNGLWINDOWPOS3DVPROC)GetOpenGLProcAddress( "glWindowPos3dv" );
		glWindowPos3f               = (PFNGLWINDOWPOS3FPROC)GetOpenGLProcAddress( "glWindowPos3f" );
		glWindowPos3fv              = (PFNGLWINDOWPOS3FVPROC)GetOpenGLProcAddress( "glWindowPos3fv" );
		glWindowPos3i               = (PFNGLWINDOWPOS3IPROC)GetOpenGLProcAddress( "glWindowPos3i" );
		glWindowPos3iv              = (PFNGLWINDOWPOS3IVPROC)GetOpenGLProcAddress( "glWindowPos3iv" );
		glWindowPos3s               = (PFNGLWINDOWPOS3SPROC)GetOpenGLProcAddress( "glWindowPos3s" );
		glWindowPos3sv              = (PFNGLWINDOWPOS3SVPROC)GetOpenGLProcAddress( "glWindowPos3sv" );
		}

	// Version 1.5 entry points
	if ( version >= Ver_15 )
		{
		glGenQueries                = (PFNGLGENQUERIESPROC)GetOpenGLProcAddress( "glGenQueries" );
		glDeleteQueries             = (PFNGLDELETEQUERIESPROC)GetOpenGLProcAddress( "glDeleteQueries" );
		glIsQuery                   = (PFNGLISQUERYPROC)GetOpenGLProcAddress( "glIsQuery" );
		glBeginQuery                = (PFNGLBEGINQUERYPROC)GetOpenGLProcAddress( "glBeginQuery" );
		glEndQuery                  = (PFNGLENDQUERYPROC)GetOpenGLProcAddress( "glEndQuery" );
		glGetQueryiv                = (PFNGLGETQUERYIVPROC)GetOpenGLProcAddress( "glGetQueryiv" );
		glGetQueryObjectiv          = (PFNGLGETQUERYOBJECTIVPROC)GetOpenGLProcAddress( "glGetQueryObjectiv" );
		glGetQueryObjectuiv         = (PFNGLGETQUERYOBJECTUIVPROC)GetOpenGLProcAddress( "glGetQueryObjectuiv" );
		glBindBuffer                = (PFNGLBINDBUFFERPROC)GetOpenGLProcAddress( "glBindBuffer" );
		glDeleteBuffers             = (PFNGLDELETEBUFFERSPROC)GetOpenGLProcAddress( "glDeleteBuffers" );
		glGenBuffers                = (PFNGLGENBUFFERSPROC)GetOpenGLProcAddress( "glGenBuffers" );
		glIsBuffer                  = (PFNGLISBUFFERPROC)GetOpenGLProcAddress( "glIsBuffer" );
		glBufferData                = (PFNGLBUFFERDATAPROC)GetOpenGLProcAddress( "glBufferData" );
		glBufferSubData             = (PFNGLBUFFERSUBDATAPROC)GetOpenGLProcAddress( "glBufferSubData" );
		glGetBufferSubData          = (PFNGLGETBUFFERSUBDATAPROC)GetOpenGLProcAddress( "glGetBufferSubData" );
		glMapBuffer                 = (PFNGLMAPBUFFERPROC)GetOpenGLProcAddress( "glMapBuffer" );
		glUnmapBuffer               = (PFNGLUNMAPBUFFERPROC)GetOpenGLProcAddress( "glUnmapBuffer" );
		glGetBufferParameteriv      = (PFNGLGETBUFFERPARAMETERIVPROC)GetOpenGLProcAddress( "glGetBufferParameteriv" );
		glGetBufferPointerv         = (PFNGLGETBUFFERPOINTERVPROC)GetOpenGLProcAddress( "glGetBufferPointerv" );
		}

	// Version 2.0 entry points
	if ( version >= Ver_20 )
		{
		glBlendEquationSeparate    = (PFNGLBLENDEQUATIONSEPARATEPROC)GetOpenGLProcAddress( "glBlendEquationSeparate" );
		glDrawBuffers              = (PFNGLDRAWBUFFERSPROC)GetOpenGLProcAddress( "glDrawBuffers" );
		glStencilOpSeparate        = (PFNGLSTENCILOPSEPARATEPROC)GetOpenGLProcAddress( "glStencilOpSeparate" );
		glStencilFuncSeparate      = (PFNGLSTENCILFUNCSEPARATEPROC)GetOpenGLProcAddress( "glStencilFuncSeparate" );
		glStencilMaskSeparate      = (PFNGLSTENCILMASKSEPARATEPROC)GetOpenGLProcAddress( "glStencilMaskSeparate" );
		glAttachShader             = (PFNGLATTACHSHADERPROC)GetOpenGLProcAddress( "glAttachShader" );
		glBindAttribLocation       = (PFNGLBINDATTRIBLOCATIONPROC)GetOpenGLProcAddress( "glBindAttribLocation" );
		glCompileShader            = (PFNGLCOMPILESHADERPROC)GetOpenGLProcAddress( "glCompileShader" );
		glCreateProgram            = (PFNGLCREATEPROGRAMPROC)GetOpenGLProcAddress( "glCreateProgram" );
		glCreateShader             = (PFNGLCREATESHADERPROC)GetOpenGLProcAddress( "glCreateShader" );
		glDeleteProgram            = (PFNGLDELETEPROGRAMPROC)GetOpenGLProcAddress( "glDeleteProgram" );
		glDeleteShader             = (PFNGLDELETESHADERPROC)GetOpenGLProcAddress( "glDeleteShader" );
		glDetachShader             = (PFNGLDETACHSHADERPROC)GetOpenGLProcAddress( "glDetachShader" );
		glDisableVertexAttribArray = (PFNGLDISABLEVERTEXATTRIBARRAYPROC)GetOpenGLProcAddress( "glDisableVertexAttribArray" );
		glEnableVertexAttribArray  = (PFNGLENABLEVERTEXATTRIBARRAYPROC)GetOpenGLProcAddress( "glEnableVertexAttribArray" );
		glGetActiveAttrib          = (PFNGLGETACTIVEATTRIBPROC)GetOpenGLProcAddress( "glGetActiveAttrib" );
		glGetActiveUniform         = (PFNGLGETACTIVEUNIFORMPROC)GetOpenGLProcAddress( "glGetActiveUniform" );
		glGetAttachedShaders       = (PFNGLGETATTACHEDSHADERSPROC)GetOpenGLProcAddress( "glGetAttachedShaders" );
		glGetAttribLocation        = (PFNGLGETATTRIBLOCATIONPROC)GetOpenGLProcAddress( "glGetAttribLocation" );
		glGetProgramiv             = (PFNGLGETPROGRAMIVPROC)GetOpenGLProcAddress( "glGetProgramiv" );
		glGetProgramInfoLog        = (PFNGLGETPROGRAMINFOLOGPROC)GetOpenGLProcAddress( "glGetProgramInfoLog" );
		glGetShaderiv              = (PFNGLGETSHADERIVPROC)GetOpenGLProcAddress( "glGetShaderiv" );
		glGetShaderInfoLog         = (PFNGLGETSHADERINFOLOGPROC)GetOpenGLProcAddress( "glGetShaderInfoLog" );
		glGetShaderSource          = (PFNGLGETSHADERSOURCEPROC)GetOpenGLProcAddress( "glGetShaderSource" );
		glGetUniformLocation       = (PFNGLGETUNIFORMLOCATIONPROC)GetOpenGLProcAddress( "glGetUniformLocation" );
		glGetUniformfv             = (PFNGLGETUNIFORMFVPROC)GetOpenGLProcAddress( "glGetUniformfv" );
		glGetUniformiv             = (PFNGLGETUNIFORMIVPROC)GetOpenGLProcAddress( "glGetUniformiv" );
		glGetVertexAttribdv        = (PFNGLGETVERTEXATTRIBDVPROC)GetOpenGLProcAddress( "glGetVertexAttribdv" );
		glGetVertexAttribfv        = (PFNGLGETVERTEXATTRIBFVPROC)GetOpenGLProcAddress( "glGetVertexAttribfv" );
		glGetVertexAttribiv        = (PFNGLGETVERTEXATTRIBIVPROC)GetOpenGLProcAddress( "glGetVertexAttribiv" );
		glGetVertexAttribPointerv  = (PFNGLGETVERTEXATTRIBPOINTERVPROC)GetOpenGLProcAddress( "glGetVertexAttribPointerv" );
		glIsProgram                = (PFNGLISPROGRAMPROC)GetOpenGLProcAddress( "glIsProgram" );
		glIsShader                 = (PFNGLISSHADERPROC)GetOpenGLProcAddress( "glIsShader" );
		glLinkProgram              = (PFNGLLINKPROGRAMPROC)GetOpenGLProcAddress( "glLinkProgram" );
		glShaderSource             = (PFNGLSHADERSOURCEPROC)GetOpenGLProcAddress( "glShaderSource" );
		glUseProgram               = (PFNGLUSEPROGRAMPROC)GetOpenGLProcAddress( "glUseProgram" );
		glUniform1f				   = (PFNGLUNIFORM1FPROC)GetOpenGLProcAddress( "glUniform1f" );
		glUniform2f				   = (PFNGLUNIFORM2FPROC)GetOpenGLProcAddress( "glUniform2f" );
		glUniform3f				   = (PFNGLUNIFORM3FPROC)GetOpenGLProcAddress( "glUniform3f" );
		glUniform4f				   = (PFNGLUNIFORM4FPROC)GetOpenGLProcAddress( "glUniform4f" );
		glUniform1i				   = (PFNGLUNIFORM1IPROC)GetOpenGLProcAddress( "glUniform1i" );
		glUniform2i				   = (PFNGLUNIFORM2IPROC)GetOpenGLProcAddress( "glUniform2i" );
		glUniform3i				   = (PFNGLUNIFORM3IPROC)GetOpenGLProcAddress( "glUniform3i" );
		glUniform4i				   = (PFNGLUNIFORM4IPROC)GetOpenGLProcAddress( "glUniform4i" );
		glUniform1fv			   = (PFNGLUNIFORM1FVPROC)GetOpenGLProcAddress( "glUniform1fv" );
		glUniform2fv			   = (PFNGLUNIFORM2FVPROC)GetOpenGLProcAddress( "glUniform2fv" );
		glUniform3fv			   = (PFNGLUNIFORM3FVPROC)GetOpenGLProcAddress( "glUniform3fv" );
		glUniform4fv			   = (PFNGLUNIFORM4FVPROC)GetOpenGLProcAddress( "glUniform4fv" );
		glUniform1iv			   = (PFNGLUNIFORM1IVPROC)GetOpenGLProcAddress( "glUniform1iv" );
		glUniform2iv			   = (PFNGLUNIFORM2IVPROC)GetOpenGLProcAddress( "glUniform2iv" );
		glUniform3iv			   = (PFNGLUNIFORM3IVPROC)GetOpenGLProcAddress( "glUniform3iv" );
		glUniform4iv               = (PFNGLUNIFORM4IVPROC)GetOpenGLProcAddress( "glUniform4iv" );
		glUniformMatrix2fv         = (PFNGLUNIFORMMATRIX2FVPROC)GetOpenGLProcAddress( "glUniformMatrix2fv" );
		glUniformMatrix3fv         = (PFNGLUNIFORMMATRIX3FVPROC)GetOpenGLProcAddress( "glUniformMatrix3fv" );
		glUniformMatrix4fv         = (PFNGLUNIFORMMATRIX4FVPROC)GetOpenGLProcAddress( "glUniformMatrix4fv" );
		glValidateProgram          = (PFNGLVALIDATEPROGRAMPROC)GetOpenGLProcAddress( "glValidateProgram" );
		glVertexAttrib1d           = (PFNGLVERTEXATTRIB1DPROC)GetOpenGLProcAddress( "glVertexAttrib1d" );
		glVertexAttrib1dv          = (PFNGLVERTEXATTRIB1DVPROC)GetOpenGLProcAddress( "glVertexAttrib1dv" );
		glVertexAttrib1f           = (PFNGLVERTEXATTRIB1FPROC)GetOpenGLProcAddress( "glVertexAttrib1f" );
		glVertexAttrib1fv          = (PFNGLVERTEXATTRIB1FVPROC)GetOpenGLProcAddress( "glVertexAttrib1fv" );
		glVertexAttrib1s           = (PFNGLVERTEXATTRIB1SPROC)GetOpenGLProcAddress( "glVertexAttrib1s" );
		glVertexAttrib1sv          = (PFNGLVERTEXATTRIB1SVPROC)GetOpenGLProcAddress( "glVertexAttrib1sv" );
		glVertexAttrib2d           = (PFNGLVERTEXATTRIB2DPROC)GetOpenGLProcAddress( "glVertexAttrib2d" );
		glVertexAttrib2dv          = (PFNGLVERTEXATTRIB2DVPROC)GetOpenGLProcAddress( "glVertexAttrib2dv" );
		glVertexAttrib2f           = (PFNGLVERTEXATTRIB2FPROC)GetOpenGLProcAddress( "glVertexAttrib2f" );
		glVertexAttrib2fv          = (PFNGLVERTEXATTRIB2FVPROC)GetOpenGLProcAddress( "glVertexAttrib2fv" );
		glVertexAttrib2s           = (PFNGLVERTEXATTRIB2SPROC)GetOpenGLProcAddress( "glVertexAttrib2s" );
		glVertexAttrib2sv          = (PFNGLVERTEXATTRIB2SVPROC)GetOpenGLProcAddress( "glVertexAttrib2sv" );
		glVertexAttrib3d           = (PFNGLVERTEXATTRIB3DPROC)GetOpenGLProcAddress( "glVertexAttrib3d" );
		glVertexAttrib3dv          = (PFNGLVERTEXATTRIB3DVPROC)GetOpenGLProcAddress( "glVertexAttrib3dv" );
		glVertexAttrib3f           = (PFNGLVERTEXATTRIB3FPROC)GetOpenGLProcAddress( "glVertexAttrib3f" );
		glVertexAttrib3fv          = (PFNGLVERTEXATTRIB3FVPROC)GetOpenGLProcAddress( "glVertexAttrib3fv" );
		glVertexAttrib3s           = (PFNGLVERTEXATTRIB3SPROC)GetOpenGLProcAddress( "glVertexAttrib3s" );
		glVertexAttrib3sv          = (PFNGLVERTEXATTRIB3SVPROC)GetOpenGLProcAddress( "glVertexAttrib3sv" );
		glVertexAttrib4Nbv         = (PFNGLVERTEXATTRIB4NBVPROC)GetOpenGLProcAddress( "glVertexAttrib4Nbv" );
		glVertexAttrib4Niv         = (PFNGLVERTEXATTRIB4NIVPROC)GetOpenGLProcAddress( "glVertexAttrib4Niv" );
		glVertexAttrib4Nsv         = (PFNGLVERTEXATTRIB4NSVPROC)GetOpenGLProcAddress( "glVertexAttrib4Nsv" );
		glVertexAttrib4Nub         = (PFNGLVERTEXATTRIB4NUBPROC)GetOpenGLProcAddress( "glVertexAttrib4Nub" );
		glVertexAttrib4Nubv        = (PFNGLVERTEXATTRIB4NUBVPROC)GetOpenGLProcAddress( "glVertexAttrib4Nubv" );
		glVertexAttrib4Nuiv        = (PFNGLVERTEXATTRIB4NUIVPROC)GetOpenGLProcAddress( "glVertexAttrib4Nuiv" );
		glVertexAttrib4Nusv        = (PFNGLVERTEXATTRIB4NUSVPROC)GetOpenGLProcAddress( "glVertexAttrib4Nusv" );
		glVertexAttrib4bv          = (PFNGLVERTEXATTRIB4BVPROC)GetOpenGLProcAddress( "glVertexAttrib4bv" );
		glVertexAttrib4d           = (PFNGLVERTEXATTRIB4DPROC)GetOpenGLProcAddress( "glVertexAttrib4d" );
		glVertexAttrib4dv          = (PFNGLVERTEXATTRIB4DVPROC)GetOpenGLProcAddress( "glVertexAttrib4dv" );
		glVertexAttrib4f           = (PFNGLVERTEXATTRIB4FPROC)GetOpenGLProcAddress( "glVertexAttrib4f" );
		glVertexAttrib4fv          = (PFNGLVERTEXATTRIB4FVPROC)GetOpenGLProcAddress( "glVertexAttrib4fv" );
		glVertexAttrib4iv          = (PFNGLVERTEXATTRIB4IVPROC)GetOpenGLProcAddress( "glVertexAttrib4iv" );
		glVertexAttrib4s           = (PFNGLVERTEXATTRIB4SPROC)GetOpenGLProcAddress( "glVertexAttrib4s" );
		glVertexAttrib4sv          = (PFNGLVERTEXATTRIB4SVPROC)GetOpenGLProcAddress( "glVertexAttrib4sv" );
		glVertexAttrib4ubv         = (PFNGLVERTEXATTRIB4UBVPROC)GetOpenGLProcAddress( "glVertexAttrib4ubv" );
		glVertexAttrib4uiv         = (PFNGLVERTEXATTRIB4UIVPROC)GetOpenGLProcAddress( "glVertexAttrib4uiv" );
		glVertexAttrib4usv         = (PFNGLVERTEXATTRIB4USVPROC)GetOpenGLProcAddress( "glVertexAttrib4usv" );
		glVertexAttribPointer      = (PFNGLVERTEXATTRIBPOINTERPROC)GetOpenGLProcAddress( "glVertexAttribPointer" );
		}



	

	#if 1
	PFNWGLSWAPINTERVALEXTPROC wglSwapIntervalEXT = (PFNWGLSWAPINTERVALEXTPROC)GetOpenGLProcAddress( "wglSwapIntervalEXT" );
	if ( wglSwapIntervalEXT != NULL )
		{
		const int kEnable = 1;
		wglSwapIntervalEXT( kEnable );
		}
	#endif
	}

void GFXShutdown( HWND hWnd )
	{
	HGLRC hRC = wglGetCurrentContext();
	assert( hRC != NULL && "Invalid rendering context" );

	wglMakeCurrent( NULL, NULL ); 			
	wglDeleteContext( hRC );											

	HDC hDC = GetDC( hWnd );
	assert( hDC != NULL && "Invalid device context" );

	ReleaseDC( hWnd, hDC ); 	
	}

int GetOpenGLVersion( void )
	{
	const GLubyte* version = glGetString( GL_VERSION );
	assert( version != NULL && "Invalid version string" );
		
	std::string ver =  reinterpret_cast<const char*>( version );
	assert( !ver.empty() && "Invalid version string" );

	char sep;
	int major, minor;
	std::istringstream verStream( ver );
	verStream >> major >> sep >> minor;

	int versionNum = major * 10 + minor;
	assert( versionNum >= 11 && "Invalid version" );

	switch ( versionNum )
		{
		case 10: return Ver_10; 
		case 11: return Ver_11; 
		case 12: return Ver_12; 
		case 13: return Ver_13; 
		case 14: return Ver_14; 
		case 15: return Ver_15; 
		case 20: return Ver_20; 
		case 21: return Ver_21; 
		}

	return Ver_Extended;
	}

void* GetOpenGLProcAddress( const char* function )
	{
	// Precondition
	assert( function != NULL && "Invalid argument" );

	return (void*)wglGetProcAddress( function );
	}

bool QueryGLExtension( const char* pExtensionName )
	{
	assert( pExtensionName != NULL && "Invalid argument" );

	const GLubyte* extensions = glGetString( GL_EXTENSIONS );
	assert( extensions != NULL && "Invalid extension string" );

	std::string name = pExtensionName;
	std::string extStr = reinterpret_cast<const char*>( extensions );
	assert( !extStr.empty() && "Invalid extension string" );

	while ( !extStr.empty() )
		{
		std::size_t idx = extStr.find_first_of( ' ' );
		std::string ext = extStr.substr( 0, idx );

		if ( name == ext )
			return true;

		extStr.erase( 0, idx + 1 );
		}

	return false;
	}

bool QueryWGLExtension( const char* pExtensionName )
	{
	assert( pExtensionName != NULL && "Invalid argument" );

	static PFNWGLGETEXTENSIONSSTRINGARBPROC wglGetExtensionsStringARB = (PFNWGLGETEXTENSIONSSTRINGARBPROC)GetOpenGLProcAddress( "wglGetExtensionsStringARB" );
	static PFNWGLGETEXTENSIONSSTRINGEXTPROC wglGetExtensionsStringEXT = (PFNWGLGETEXTENSIONSSTRINGEXTPROC)GetOpenGLProcAddress( "wglGetExtensionsStringEXT" );

	const GLubyte* extensions = NULL;
	if ( wglGetExtensionsStringARB == NULL )
		{
		if ( wglGetExtensionsStringEXT == NULL )
			{
			return false;
			}
		else
			{
			extensions = (const GLubyte*)wglGetExtensionsStringEXT();
			}
		}
	else
		{
		HDC hDC = wglGetCurrentDC();
		assert( hDC != NULL && "Invalid device context" );

		extensions = (const GLubyte*)wglGetExtensionsStringARB( hDC );
		}

	std::string name = pExtensionName;
	std::string extStr = reinterpret_cast<const char*>( extensions );
	assert( !extStr.empty() && "Invalid extension string" );

	while ( !extStr.empty() )
		{
		std::size_t idx = extStr.find_first_of( ' ' );
		std::string ext = extStr.substr( 0, idx );

		if ( name == ext )
			return true;

		extStr.erase( 0, idx + 1 );
		}

	return false;
	}


const char* GetFrameStats( float dt ) 
	{
	// Build frames per second
	static int fps      = 60;
	static float frames = 0;
	static float time   = 0.0f;

	frames++;
	time += dt;
	if ( time > 1.0 )
		{
		fps = int( frames / time );
		frames = 0;
		time = 0.0;
		}

	// Build stats
	GLint vp[4];
	glGetIntegerv( GL_VIEWPORT, vp );

	GLint nbAlphaBits;
	glGetIntegerv( GL_ALPHA_BITS, &nbAlphaBits );
	GLint nbRedBits;
	glGetIntegerv( GL_RED_BITS, &nbRedBits );
	GLint nbGreenBits;
	glGetIntegerv( GL_GREEN_BITS, &nbGreenBits );
	GLint nbBlueBits;
	glGetIntegerv( GL_BLUE_BITS, &nbBlueBits );
	GLint nbDepthBits;
	glGetIntegerv( GL_DEPTH_BITS, &nbDepthBits );
	GLint nbStencilBits;
	glGetIntegerv( GL_STENCIL_BITS, &nbStencilBits );

	std::ostringstream oss;
	oss << "FPS: " << fps 
		<< "  ("   << vp[2] << "x" << vp[3] << ") "
		<< "A"     << nbAlphaBits
		<< "R"     << nbRedBits
		<< "G"     << nbGreenBits
		<< "B"     << nbBlueBits
		<< " (D"   << nbDepthBits
		<< "S"     << nbStencilBits
		<< ")";

	// TODO: Is this safe...?
	static std::string res;

	res = oss.str();
	return res.c_str();
	}

const char* GetDeviceStats( void ) 
	{
	static const std::string stats = std::string( reinterpret_cast<const char*>( glGetString( GL_RENDERER ) ) )
								   + " OpenGL version: "
								   + std::string( reinterpret_cast<const char*>( glGetString( GL_VERSION ) ) );

	return stats.c_str();
	}



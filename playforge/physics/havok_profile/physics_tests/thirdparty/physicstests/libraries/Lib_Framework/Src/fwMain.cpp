//-----------------------------------------------------------------------------
//  fwMain.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------

#include "fw.h"
#include "fwInternal.h"

#include "Graphic/Environment.hpp"





//--------------------------
// Callback functions
//--------------------------
fwUpdateCallback fwOnUpdate = NULL;
fwRenderCallback fwOnRender = NULL;

fwKeyboardCallback fwOnKeyboardEvent = NULL;
fwMouseCallback fwOnMouseEvent = NULL;




void fwOnUpdateInternal( float dt, float t )
	{
	if ( fwOnUpdate )
		{
		fwOnUpdate( dt, t );
		}
	}


void fwOnRenderInternal( float dt, float t )
	{
	fwBeginFrame( dt, t );
	if ( fwOnRender )
		{
		fwOnRender( dt, t );
		}
	
	fwEndFrame( dt, t );
	}


void fwOnResizeInternal( int w, int h )
	{
	fwViewResize( w, h );
	}


void fwOnKeyboardEventInternal( int key, bool bKeyDown, bool bAltDown )
	{
	fwViewHandleKeyboardEvent( key, bKeyDown, bAltDown );

	if ( fwOnKeyboardEvent )
		{
		fwOnKeyboardEvent( key, bKeyDown, bAltDown );
		}
	}


void fwOnMouseEventInternal( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int xPos, int yPos )
	{
	fwViewHandleMouseEvent( bLButtonDown, bMButtonDown, bRButtonDown, nMouseWheelDelta, xPos, yPos );

	if ( fwOnMouseEvent )
		{
		fwOnMouseEvent( bLButtonDown, bMButtonDown, bRButtonDown, nMouseWheelDelta, xPos, yPos );
		}
	}


LRESULT CALLBACK fwMsgProc( HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam )
	{
	// Consolidate the keyboard messages and pass them to the app's keyboard callback
	if( msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN ||  
		msg == WM_KEYUP   || msg == WM_SYSKEYUP )
		{
		static const DWORD kMask = (1 << 29);

		int key = (int)wParam;

		// Handle ESCAPE key for program termination
		if ( key == VK_ESCAPE )
			{
			PostMessage( hWnd, WM_CLOSE, 0, 0 );

			return 0;
			}

		bool bKeyDown = ( msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN );
		bool bAltDown = ( (lParam & kMask) != 0 );

		fwOnKeyboardEventInternal( key, bKeyDown, bAltDown );  

		return 0;
		}

	// Consolidate the mouse button messages and pass them to the app's mouse callback
	if( msg == WM_LBUTTONDOWN ||
		msg == WM_LBUTTONUP   ||
		msg == WM_MBUTTONDOWN ||
		msg == WM_MBUTTONUP   ||
		msg == WM_RBUTTONDOWN ||
		msg == WM_RBUTTONUP   ||
		msg == WM_MOUSEWHEEL  || 
		msg == WM_MOUSEMOVE )
		{
		int xPos = (short)LOWORD( lParam );
		int yPos = (short)HIWORD( lParam );

		int nMouseWheelDelta = 0;
		if( msg == WM_MOUSEWHEEL )
			{	
			POINT pt;
			pt.x = xPos; pt.y = yPos;
			ScreenToClient( hWnd, &pt );
			xPos = pt.x; yPos = pt.y;

			nMouseWheelDelta = (short)HIWORD(wParam) / WHEEL_DELTA;
			}

		int nMouseButtonState = LOWORD(wParam);
		bool bLButton = ( (nMouseButtonState & MK_LBUTTON) != 0 );
		bool bMButton = ( (nMouseButtonState & MK_MBUTTON) != 0 );
		bool bRButton = ( (nMouseButtonState & MK_RBUTTON) != 0 );

		fwOnMouseEventInternal( bLButton, bMButton, bRButton, nMouseWheelDelta, xPos, yPos );

		return 0;
		}

	switch ( msg )
		{
		case WM_CREATE:
			GFXStartup( hWnd );
			fwInitRender();
			return 0;

		case WM_SIZE:
			if(wParam != SIZE_MINIMIZED)
				fwOnResizeInternal( LOWORD( lParam ),HIWORD( lParam ) );
			return 0;

		case WM_CLOSE:
			fwExitRender();
			GFXShutdown( hWnd );
			DestroyWindow( hWnd );
			return 0;

		case WM_DESTROY:
			PostQuitMessage( 0 );
			return 0;	

		default:		
			break;
		}

	return DefWindowProc( hWnd, msg, wParam, lParam );
	}



void fwInit( void )
	{
	//
	// Create window 
	//
	WNDCLASS wc;												
	memset( &wc, 0, sizeof( WNDCLASS ) );							

	wc.style			= CS_HREDRAW | CS_VREDRAW | CS_OWNDC;		
	wc.lpfnWndProc		= ( WNDPROC )fwMsgProc;					    
	wc.cbClsExtra		= 0;										
	wc.cbWndExtra		= 0;										
	wc.hInstance		= GetModuleHandle( NULL );					
	wc.hIcon			= LoadIcon( NULL, IDI_WINLOGO );			
	wc.hCursor			= LoadCursor( NULL, IDC_ARROW );			
	wc.hbrBackground	= ( HBRUSH )GetStockObject( NULL_BRUSH );   
	wc.lpszMenuName		= NULL;										
	wc.lpszClassName	= "FW_CLASS";								

	RegisterClass( &wc );

	// Create the window
	HWND hWnd = CreateWindowEx( WS_EX_APPWINDOW | WS_EX_WINDOWEDGE,										
								"FW_CLASS",						    		   
								"fw",	 										
								WS_OVERLAPPEDWINDOW | WS_CLIPSIBLINGS | WS_CLIPCHILDREN,											
								CW_USEDEFAULT, CW_USEDEFAULT,										
								CW_USEDEFAULT, CW_USEDEFAULT,
								NULL,											
								NULL,											
								GetModuleHandle( NULL ),						
								NULL );											
											
	ShowWindow( hWnd, SW_SHOW );											
	SetForegroundWindow( hWnd );											
	SetFocus( hWnd );	
	}


void fwUpdateFunc( fwUpdateCallback OnUpdate )
	{
	fwOnUpdate = OnUpdate;
	}


void fwRenderFunc( fwRenderCallback OnRender )
	{
	fwOnRender = OnRender;
	}


void fwKeyboardFunc( fwKeyboardCallback OnKeyboardEvent )
	{
	fwOnKeyboardEvent = OnKeyboardEvent;
	}


void fwMouseFunc( fwMouseCallback OnMouseEvent )
	{
	fwOnMouseEvent = OnMouseEvent;
	}


void fwSimulationLoop( void )
	{
	// Enter game loop
	MSG msg;
	memset( &msg, 0, sizeof( MSG ) );

	fwGetGlobalTimer().Reset();
	fwGetGlobalTimer().Start();
	
	while( msg.message != WM_QUIT )
		{
		if( PeekMessage( &msg, NULL, 0U, 0U, PM_REMOVE ) )
			{
			TranslateMessage( &msg );
			DispatchMessage( &msg );
			}
		else
			{
			double t  = fwGetGlobalTimer().GetAbsoluteTime();
			double dt = fwGetGlobalTimer().GetElapsedTime();
		
		
			// Idle
			fwOnUpdateInternal( static_cast< float >( dt ), static_cast< float >( t ) );
	
			fwOnRenderInternal( static_cast< float >( dt ), static_cast< float >( t ) );
			}
		}
	}
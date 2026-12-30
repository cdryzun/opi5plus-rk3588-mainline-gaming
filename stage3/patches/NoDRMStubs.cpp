// Gamescope 3.17.x does not link without Backends/DRMBackend.cpp: two DRM-owned globals are referenced from
// steamcompmgr.cpp / wlserver.cpp. We build WITHOUT the DRM backend (Valve gamescope issue #2070), so provide inert definitions.
#include "convar.h"

int g_nDynamicRefreshHz = 0;
gamescope::ConVar<bool> cv_drm_debug_disable_explicit_sync( "drm_debug_disable_explicit_sync", false, "Stub: the DRM backend is not built in this binary." );

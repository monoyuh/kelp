/*
 * Kelp WM build configuration (derived from IceWM 4.2.0).
 * Pure X11: no XRender/XComposite/XDamage/XFix/XCursor/Xrandr/Xinerama/XRes,
 * no Xft/fontconfig/freetype, no Imlib2/gdk-pixbuf, no session manager,
 * no NLS/iconv/fribidi, no sound.
 */
#ifndef __CONFIG_H__
#define __CONFIG_H__

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>

#define PACKAGE "kelp-wm"
#define PACKAGE_NAME "kelp-wm"
#define PACKAGE_TARNAME "kelp-wm"
#define PACKAGE_VERSION "4.2.0"
#define PACKAGE_STRING "kelp-wm 4.2.0"
#define PACKAGE_BUGREPORT "https://github.com/monoyuh/kelp/issues"
#define PACKAGE_URL "https://github.com/monoyuh/kelp"
#define VERSION "4.2.0"

#define HOSTCPU "x86_64"
#define HOSTOS "Linux"

#define SELECT_TYPE_ARG1 int
#define SELECT_TYPE_ARG234 (fd_set *)
#define SELECT_TYPE_ARG5 (struct timeval *)

#define HAVE_BACKTRACE_SYMBOLS_FD 1
#define HAVE_MEMRCHR 1
#define HAVE_SYSCTL 1
#define HAVE_EXECINFO_H 1
#define HAVE_SCHED_H 1
#define HAVE_XINTERNATOMS 1

#define LIBDIR "/usr/share/icewm"
#define CFGDIR "/etc/icewm"
#define DOCDIR "/usr/share/doc/kelp-wm"
#define LOCDIR "/usr/share/locale"
#define DATADIR "/usr/share"
#define ICEHELPIDX "/usr/share/doc/kelp-wm/kelp-wm.html"

#define CONFIG_XPM 1
#define CONFIG_SHAPE 1
#define CONFIG_COREFONTS 1

#define XTERMCMD "underterm"

#define CONFIG_DEFAULT_THEME "KelpAurora/default.theme"
#define CONFIG_DEFAULT_BACKGROUND ""

#endif /* __CONFIG_H__ */

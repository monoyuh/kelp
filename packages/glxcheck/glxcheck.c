/* glxcheck — tiny GLX smoke-test client.
 *
 * Opens an X display using the caller's DISPLAY/XAUTHORITY, asks GLX for a
 * visual and direct rendering context, creates a small window, clears it
 * and prints the GL renderer/version. Used by the CI smoke tests and handy
 * on real hardware to confirm Mesa's GLX stack actually renders.
 */
#include <stdio.h>
#include <stdlib.h>

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <GL/gl.h>
#include <GL/glx.h>

int
main(void)
{
    Display *dpy;
    int errbase = 0, eventbase = 0;
    int major = 0, minor = 0;
    XVisualInfo *vi = NULL;
    GLXContext ctx = NULL;
    Colormap cmap;
    XSetWindowAttributes swa;
    Window win;
    const char *renderer;
    const char *version;
    int attrs[] = {
        GLX_RGBA,
        GLX_RED_SIZE, 1,
        GLX_GREEN_SIZE, 1,
        GLX_BLUE_SIZE, 1,
        GLX_DOUBLEBUFFER,
        None
    };
    int simple_attrs[] = { GLX_RGBA, None };

    dpy = XOpenDisplay(NULL);
    if (!dpy) {
        fprintf(stderr, "glxcheck: cannot open display %s\n",
                getenv("DISPLAY") ? getenv("DISPLAY") : "(unset)");
        return 2;
    }
    if (!glXQueryExtension(dpy, &errbase, &eventbase)) {
        fprintf(stderr, "glxcheck: X server has no GLX extension\n");
        XCloseDisplay(dpy);
        return 3;
    }
    if (!glXQueryVersion(dpy, &major, &minor)) {
        fprintf(stderr, "glxcheck: glXQueryVersion failed\n");
        XCloseDisplay(dpy);
        return 4;
    }
    printf("glxcheck: glx=%d.%d client=%s\n", major, minor,
           glXGetClientString(dpy, GLX_VERSION));

    vi = glXChooseVisual(dpy, DefaultScreen(dpy), attrs);
    if (!vi)
        vi = glXChooseVisual(dpy, DefaultScreen(dpy), simple_attrs);
    if (!vi) {
        fprintf(stderr, "glxcheck: no GLX visual available\n");
        XCloseDisplay(dpy);
        return 5;
    }

    ctx = glXCreateContext(dpy, vi, NULL, True);
    if (!ctx)
        ctx = glXCreateContext(dpy, vi, NULL, False);
    if (!ctx) {
        fprintf(stderr, "glxcheck: glXCreateContext failed\n");
        XFree(vi);
        XCloseDisplay(dpy);
        return 6;
    }

    cmap = XCreateColormap(dpy, RootWindow(dpy, vi->screen), vi->visual,
                           AllocNone);
    swa.colormap = cmap;
    swa.event_mask = ExposureMask | StructureNotifyMask;
    win = XCreateWindow(dpy, RootWindow(dpy, vi->screen), 0, 0, 64, 64, 0,
                        vi->depth, InputOutput, vi->visual,
                        CWColormap | CWEventMask, &swa);
    if (!win) {
        fprintf(stderr, "glxcheck: XCreateWindow failed\n");
        glXDestroyContext(dpy, ctx);
        XFree(vi);
        XCloseDisplay(dpy);
        return 7;
    }
    XMapWindow(dpy, win);
    XSync(dpy, False);

    if (!glXMakeCurrent(dpy, win, ctx)) {
        fprintf(stderr, "glxcheck: glXMakeCurrent failed\n");
        XDestroyWindow(dpy, win);
        glXDestroyContext(dpy, ctx);
        XFree(vi);
        XCloseDisplay(dpy);
        return 8;
    }

    renderer = (const char *)glGetString(GL_RENDERER);
    version = (const char *)glGetString(GL_VERSION);
    printf("glxcheck: direct=%s\n", glXIsDirect(dpy, ctx) ? "yes" : "no");
    printf("glxcheck: renderer=%s\n", renderer ? renderer : "(null)");
    printf("glxcheck: glversion=%s\n", version ? version : "(null)");
    if (!renderer || !version) {
        fprintf(stderr, "glxcheck: glGetString returned null\n");
        glXMakeCurrent(dpy, None, NULL);
        XDestroyWindow(dpy, win);
        glXDestroyContext(dpy, ctx);
        XFree(vi);
        XCloseDisplay(dpy);
        return 9;
    }

    glClearColor(0.2f, 0.4f, 0.6f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    glFinish();
    glXSwapBuffers(dpy, win);
    if (glGetError() != GL_NO_ERROR) {
        fprintf(stderr, "glxcheck: GL error during clear/swap\n");
        glXMakeCurrent(dpy, None, NULL);
        XDestroyWindow(dpy, win);
        glXDestroyContext(dpy, ctx);
        XFree(vi);
        XCloseDisplay(dpy);
        return 10;
    }

    glXMakeCurrent(dpy, None, NULL);
    XDestroyWindow(dpy, win);
    glXDestroyContext(dpy, ctx);
    XFree(vi);
    XCloseDisplay(dpy);
    printf("glxcheck: OK\n");
    return 0;
}

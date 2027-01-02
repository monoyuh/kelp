/* kelp-wm benchmark client: measures map, activate/raise and Alt-Tab
 * latency against a live X server using XTest for the key events.
 *
 * Usage:
 *   xbench bench [nwins] [cycles] [timeout_ms]
 *   xbench spawn TITLE SECONDS
 */
#define _GNU_SOURCE
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/keysym.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <errno.h>
#include <sys/select.h>

extern int XTestFakeKeyEvent(Display *dpy, unsigned int keycode, int is_press, unsigned long delay);
extern int XTestQueryExtension(Display *dpy, int *ev, int *er, int *maj, int *min);

static int ignore_xerror(Display *d, XErrorEvent *e) { (void)d; (void)e; return 0; }

static Display *dpy;
static Window root;
static Atom A_NET_ACTIVE_WINDOW, A_NET_CLIENT_LIST, A_NET_CLIENT_LIST_STACKING,
            A_NET_WM_NAME, A_UTF8_STRING, A_WM_PROTOCOLS, A_WM_DELETE_WINDOW;

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1.0e6;
}

static int cmp_double(const void *a, const void *b) {
    double x = *(const double*)a, y = *(const double*)b;
    return (x > y) - (x < y);
}

static Window make_window(const char *title, int x, int y, int w, int h, int map) {
    Window win = XCreateSimpleWindow(dpy, root, x, y, w, h, 0, 0, 0x183028);
    XStoreName(dpy, win, title);
    XChangeProperty(dpy, win, A_NET_WM_NAME, A_UTF8_STRING, 8, PropModeReplace,
                    (unsigned char*)title, strlen(title));
    XClassHint ch;
    ch.res_name = (char*)"xbench";
    ch.res_class = (char*)"XBench";
    XSetClassHint(dpy, win, &ch);
    Atom protos[1] = { A_WM_DELETE_WINDOW };
    XSetWMProtocols(dpy, win, protos, 1);
    XSelectInput(dpy, win, StructureNotifyMask | PropertyChangeMask);
    if (map) XMapRaised(dpy, win);
    return win;
}

static Window get_active(void) {
    Atom type; int fmt; unsigned long n, after; unsigned char *data = NULL;
    Window win = None;
    if (XGetWindowProperty(dpy, root, A_NET_ACTIVE_WINDOW, 0, 1, False, XA_WINDOW,
                           &type, &fmt, &n, &after, &data) == Success && data) {
        if (n >= 1 && fmt == 32) win = *(Window*)data;
        XFree(data);
    }
    return win;
}

static Window get_top_stacking(void) {
    Atom type; int fmt; unsigned long n, after; unsigned char *data = NULL;
    Window win = None;
    if (XGetWindowProperty(dpy, root, A_NET_CLIENT_LIST_STACKING, 0, 1024, False, XA_WINDOW,
                           &type, &fmt, &n, &after, &data) == Success && data) {
        if (n >= 1 && fmt == 32) win = ((Window*)data)[n - 1];
        XFree(data);
    }
    return win;
}

static int wait_map_notify(Window win, double timeout_ms) {
    double deadline = now_ms() + timeout_ms;
    for (;;) {
        while (XPending(dpy)) {
            XEvent ev;
            XNextEvent(dpy, &ev);
            if (ev.type == MapNotify && ev.xmap.window == win) return 0;
        }
        double left = deadline - now_ms();
        if (left <= 0) return -1;
        fd_set fds; FD_ZERO(&fds); FD_SET(ConnectionNumber(dpy), &fds);
        struct timeval tv = { 0, (long)((left > 20 ? 20 : left) * 1000) };
        int r = select(ConnectionNumber(dpy) + 1, &fds, NULL, NULL, &tv);
        if (r > 0) {
            XEvent ev;
            XNextEvent(dpy, &ev);
            if (ev.type == MapNotify && ev.xmap.window == win) return 0;
        }
    }
}

static void drain_events(void) {
    while (XPending(dpy)) {
        XEvent ev;
        XNextEvent(dpy, &ev);
    }
}

static void send_active(Window w) {
    XEvent ev;
    memset(&ev, 0, sizeof ev);
    ev.xclient.type = ClientMessage;
    ev.xclient.window = w;
    ev.xclient.message_type = A_NET_ACTIVE_WINDOW;
    ev.xclient.format = 32;
    ev.xclient.data.l[0] = 2; /* pager */
    ev.xclient.data.l[1] = CurrentTime;
    XSendEvent(dpy, root, False, SubstructureRedirectMask | SubstructureNotifyMask, &ev);
    XFlush(dpy);
}

static void fake_key(KeySym ks, int press) {
    unsigned int kc = XKeysymToKeycode(dpy, ks);
    XTestFakeKeyEvent(dpy, kc, press, 0);
    XFlush(dpy);
}

static Window find_switch_window(void) {
    Window rr, pr, *children = NULL, found = None;
    unsigned int n = 0;
    if (XQueryTree(dpy, root, &rr, &pr, &children, &n) && children) {
        for (unsigned int i = 0; i < n; i++) {
            XWindowAttributes wa;
            char *name = NULL;
            if (XGetWindowAttributes(dpy, children[i], &wa) &&
                wa.map_state == IsViewable &&
                XFetchName(dpy, children[i], &name) && name) {
                if (strcmp(name, "IceSwitch") == 0)
                    found = children[i];
                XFree(name);
            }
            if (found) break;
        }
        XFree(children);
    }
    return found;
}

static int is_bench_window(Window w, Window *wins, int nwins) {
    for (int i = 0; i < nwins; i++) if (wins[i] == w) return 1;
    return 0;
}

static double wait_until_active(Window old, Window target, Window *wins, int nwins,
                                int want_stacking, double timeout_ms, Window *out) {
    double t0 = now_ms(), deadline = t0 + timeout_ms;
    for (;;) {
        Window cur = get_active();
        Window top = get_top_stacking();
        if (cur != None && cur != old && is_bench_window(cur, wins, nwins) &&
            (target == None || cur == target) &&
            (!want_stacking || top == cur)) {
            if (out) *out = cur;
            return now_ms() - t0;
        }
        if (now_ms() >= deadline) {
            if (out) *out = cur;
            return -1.0;
        }
        usleep(300);
    }
}

static double wait_switch_popup(double timeout_ms) {
    double t0 = now_ms();
    while (now_ms() - t0 < timeout_ms) {
        if (find_switch_window() != None) return now_ms() - t0;
        usleep(300);
    }
    return -1.0;
}

/* Wait for Alt release to commit: popup gone and active is a bench window
 * other than the window active before Alt-Tab. */
static double wait_alt_commit(Window old, Window *wins, int nwins, double timeout_ms, Window *out) {
    double t0 = now_ms(), deadline = t0 + timeout_ms;
    for (;;) {
        Window cur = get_active();
        if (find_switch_window() == None && cur != None && cur != old &&
            is_bench_window(cur, wins, nwins)) {
            if (out) *out = cur;
            return now_ms() - t0;
        }
        if (now_ms() >= deadline) {
            if (out) *out = cur;
            return -1.0;
        }
        usleep(300);
    }
}

static void report(const char *name, double *v, int n) {
    int m = 0;
    for (int i = 0; i < n; i++) if (v[i] >= 0) v[m++] = v[i];
    if (m == 0) {
        printf("%-22s no successful samples (of %d)\n", name, n);
        return;
    }
    qsort(v, m, sizeof(double), cmp_double);
    double sum = 0; for (int i = 0; i < m; i++) sum += v[i];
    double p95 = v[(int)(0.95 * (m - 1))];
    printf("%-22s n=%d/%d  min=%.3f  med=%.3f  mean=%.3f  p95=%.3f  max=%.3f ms\n",
           name, m, n, v[0], v[m/2], sum/m, p95, v[m-1]);
}

static int bench(int nwins, int cycles, int timeout_ms) {
    if (nwins < 2) nwins = 2;
    Window *wins = calloc(nwins, sizeof(Window));
    char title[64];
    for (int i = 0; i < nwins; i++) {
        snprintf(title, sizeof title, "Bench-%d", i);
        wins[i] = make_window(title, 120 + i * 40, 100 + i * 30, 420, 260, 0);
    }
    XSync(dpy, False);
    for (int i = 0; i < nwins; i++) {
        XMapRaised(dpy, wins[i]);
        if (wait_map_notify(wins[i], 2000) != 0) {
            fprintf(stderr, "initial map timeout for %d\n", i);
            return 1;
        }
    }
    fprintf(stderr, "wins:");
    for (int i = 0; i < nwins; i++) fprintf(stderr, " %lx", (unsigned long)wins[i]);
    fprintf(stderr, "\n");

    send_active(wins[0]);
    Window active = None;
    if (wait_until_active(None, wins[0], wins, nwins, 0, 2000, &active) < 0) {
        fprintf(stderr, "initial activate failed\n");
        return 1;
    }
    XSync(dpy, False);

    int n = cycles;
    double *mapv = calloc(n, sizeof(double));
    double *raisev = calloc(n, sizeof(double));
    double *tabv = calloc(n, sizeof(double));
    double *tabp = calloc(n, sizeof(double));
    double *tabc = calloc(n, sizeof(double));

    { int ev, er, maj, min; int xt = XTestQueryExtension(dpy, &ev, &er, &maj, &min);
      printf("XTEST %s (%d.%d)\n", xt ? "available" : "missing", maj, min); }

    const int warm = 3;
    for (int ci = 0; ci < n + warm; ci++) {
        int i = ci - warm;
        double mval = -1, rval = -1, pval = -1, cval = -1, tval = -1;
        Window got = None;

        /* ---- map latency: create + map a temporary window ---- */
        Window w = make_window("Map-temp", 200 + (ci % 5) * 30, 180 + (ci % 4) * 20,
                               240, 140, 0);
        XSync(dpy, False);
        double t0 = now_ms();
        XMapRaised(dpy, w);
        XFlush(dpy);
        if (wait_map_notify(w, timeout_ms) == 0)
            mval = now_ms() - t0;
        XDestroyWindow(dpy, w);
        XSync(dpy, False);
        /* let the WM restore focus to a real window before measuring on */
        Window settle = None;
        if (wait_until_active(None, None, wins, nwins, 0, timeout_ms, &settle) < 0) {
            fprintf(stderr, "cycle %d: focus did not settle after map-temp\n", ci);
        }

        /* ---- activate/raise latency: EWMH _NET_ACTIVE_WINDOW ---- */
        Window cur = get_active();
        Window target = wins[0];
        for (int k = 0; k < nwins; k++) if (wins[k] != cur) { target = wins[k]; break; }
        drain_events();
        t0 = now_ms();
        send_active(target);
        got = None;
        rval = wait_until_active(cur, target, wins, nwins, 1, timeout_ms, &got);
        if (rval >= 0) rval = now_ms() - t0;

        /* ---- Alt-Tab: press Alt, press Tab, wait for popup, release Alt,
         * wait for popup gone and focus committed to a different window. ---- */
        cur = get_active();
        drain_events();
        fake_key(XK_Alt_L, 1);
        usleep(30000);               /* let the modifier state settle */
        XTestFakeKeyEvent(dpy, XKeysymToKeycode(dpy, XK_Tab), 1, 0);
        XFlush(dpy);
        double popup = wait_switch_popup(timeout_ms);
        if (popup >= 0) {
            pval = popup;
            usleep(20000);           /* observe preview focus before release */
            double trel = now_ms();
            fake_key(XK_Alt_L, 0);
            got = None;
            double commit_end = wait_alt_commit(cur, wins, nwins, timeout_ms, &got);
            if (commit_end >= 0) {
                cval = now_ms() - trel;
                tval = pval + cval;
            }
            XTestFakeKeyEvent(dpy, XKeysymToKeycode(dpy, XK_Tab), 0, 0);
            XFlush(dpy);
        }
        if (pval < 0 || cval < 0) {
            Window sw = find_switch_window();
            fprintf(stderr, "alt-tab fail cycle=%d popup=%.1f commit=%.1f active=%lx cur=%lx switch=%lx\n",
                    ci, pval, cval, (unsigned long)get_active(), (unsigned long)cur,
                    (unsigned long)sw);
            if (sw) { fake_key(XK_Escape, 1); fake_key(XK_Escape, 0); usleep(20000); }
            fake_key(XK_Alt_L, 0);
            XTestFakeKeyEvent(dpy, XKeysymToKeycode(dpy, XK_Tab), 0, 0);
            XFlush(dpy);
            usleep(20000);
            send_active(wins[0]);
            wait_until_active(None, wins[0], wins, nwins, 0, 500, &settle);
        }
        if (i >= 0) {
            mapv[i] = mval; raisev[i] = rval;
            tabp[i] = pval; tabc[i] = cval; tabv[i] = tval;
        }
        usleep(5000);
    }

    /* validate stacking order: activate wins[1], check it is on top */
    Window before = get_active();
    send_active(wins[1]);
    Window dummy = None;
    wait_until_active(before, wins[1], wins, nwins, 1, 2000, &dummy);
    printf("window count=%d cycles=%d; active=%lx top_stacking=%lx (expected %lx)\n",
           nwins, cycles, (unsigned long)get_active(), (unsigned long)get_top_stacking(),
           (unsigned long)wins[1]);

    report("map", mapv, n);
    report("activate/raise", raisev, n);
    report("alt-tab popup", tabp, n);
    report("alt-tab commit", tabc, n);
    report("alt-tab total", tabv, n);

    for (int i = 0; i < nwins; i++) XDestroyWindow(dpy, wins[i]);
    XSync(dpy, False);
    return 0;
}

int main(int argc, char **argv) {
    dpy = XOpenDisplay(NULL);
    if (!dpy) { fprintf(stderr, "cannot open display\n"); return 2; }
    XSetErrorHandler(ignore_xerror);
    root = DefaultRootWindow(dpy);
    A_NET_ACTIVE_WINDOW = XInternAtom(dpy, "_NET_ACTIVE_WINDOW", False);
    A_NET_CLIENT_LIST = XInternAtom(dpy, "_NET_CLIENT_LIST", False);
    A_NET_CLIENT_LIST_STACKING = XInternAtom(dpy, "_NET_CLIENT_LIST_STACKING", False);
    A_NET_WM_NAME = XInternAtom(dpy, "_NET_WM_NAME", False);
    A_UTF8_STRING = XInternAtom(dpy, "UTF8_STRING", False);
    A_WM_PROTOCOLS = XInternAtom(dpy, "WM_PROTOCOLS", False);
    A_WM_DELETE_WINDOW = XInternAtom(dpy, "WM_DELETE_WINDOW", False);

    if (argc >= 2 && strcmp(argv[1], "bench") == 0) {
        int nwins = argc > 2 ? atoi(argv[2]) : 3;
        int cycles = argc > 3 ? atoi(argv[3]) : 30;
        int timeout = argc > 4 ? atoi(argv[4]) : 2000;
        return bench(nwins, cycles, timeout);
    }
    if (argc >= 2 && strcmp(argv[1], "spawn") == 0) {
        const char *title = argc > 2 ? argv[2] : "spawn";
        int secs = argc > 3 ? atoi(argv[3]) : 30;
        Window w = make_window(title, 100, 100, 420, 260, 1);
        XSync(dpy, False);
        printf("0x%lx\n", (unsigned long)w); fflush(stdout);
        double end = now_ms() + secs * 1000.0;
        while (now_ms() < end) {
            while (XPending(dpy)) {
                XEvent ev; XNextEvent(dpy, &ev);
                if (ev.type == ClientMessage && ev.xclient.message_type == A_WM_PROTOCOLS &&
                    (Atom)ev.xclient.data.l[0] == A_WM_DELETE_WINDOW) return 0;
                if (ev.type == DestroyNotify) return 0;
            }
            usleep(10000);
        }
        return 0;
    }
    fprintf(stderr, "usage: xbench bench [nwins] [cycles] [timeout_ms] | spawn TITLE SECONDS\n");
    return 2;
}

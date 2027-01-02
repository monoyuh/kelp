/*
 * kelp-install-gui — small X11 graphical front end for kelp-install.
 *
 * It links only against Xlib, Xft, fontconfig and FreeType (all already in
 * the live X11/Kelp WM image) and has no toolkit or daemon dependency. The GUI
 * collects a target disk, hostname, user and passwords, asks for confirmation,
 * writes a temporary mode-0600 config file and runs /usr/bin/kelp-install.
 * The CLI installer remains the canonical implementation and is also
 * available for serial/headless installs.
 */
#define _GNU_SOURCE
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <X11/Xatom.h>
#include <X11/Xft/Xft.h>

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef GUI_VERSION
#define GUI_VERSION "0.4.0"
#endif

#define WIN_W 760
#define WIN_H 700
#define MAX_DISKS 16
#define MAX_VISIBLE_DISKS 8
#define NFIELDS 5
#define FIELD_MAX 120
#define INSTALLER "/usr/bin/kelp-install"

enum {
    PAGE_FORM = 0,
    PAGE_CONFIRM,
    PAGE_INSTALLING,
    PAGE_DONE,
    PAGE_FAILED
};

typedef struct {
    char name[32];
    char model[96];
    unsigned long long bytes;
    int removable;
} Disk;

static Display *dpy;
static int screen_no;
static Visual *visual;
static Colormap colormap;
static Window win;
static Pixmap backbuf;
static GC gc;
static XftDraw *xdraw;
static XftFont *font_title, *font_head, *font_body, *font_small, *font_mono;
static Atom wm_delete;
static int screen_w, screen_h;
static int running = 1;
static int dirty = 1;

static XftColor c_bg, c_panel, c_panel2, c_panel3, c_accent, c_accent2;
static XftColor c_text, c_muted, c_dim, c_danger, c_ok, c_black;

static Disk disks[MAX_DISKS];
static int ndisks = 0;
static int sel_disk = 0;

static const char *field_labels[NFIELDS] = {
    "Hostname", "Username", "Password", "Confirm password", "Root password"
};
static const int field_secret[NFIELDS] = { 0, 0, 1, 1, 1 };
static char field_val[NFIELDS][FIELD_MAX + 1];
static int focus_field = 0;

static int page = PAGE_FORM;
static char message[256];
static pid_t child_pid = -1;
static char conf_path[160];
static char log_path[160];
static char log_tail[2048];

/* Button / hitbox coordinates, kept in one place for drawing and events. */
#define DISK_X 32
#define DISK_Y 140
#define DISK_W 300
#define DISK_H 50
#define DISK_STEP 56
#define FIELD_X 356
#define FIELD_W 372
#define FIELD_Y 130
#define FIELD_STEP 62
#define FIELD_H 36
#define BTN_INSTALL_X 428
#define BTN_INSTALL_Y 636
#define BTN_INSTALL_W 184
#define BTN_INSTALL_H 44
#define BTN_QUIT_X 624
#define BTN_QUIT_Y 636
#define BTN_QUIT_W 104
#define BTN_QUIT_H 44
#define CONF_CANCEL_X 216
#define CONF_ERASE_X 390
#define CONF_BTN_Y 528
#define CONF_BTN_W 194
#define CONF_BTN_H 44

static int inside(int x, int y, int bx, int by, int bw, int bh) {
    return x >= bx && y >= by && x < bx + bw && y < by + bh;
}

static int alloc_color(XftColor *out, int r, int g, int b) {
    XRenderColor rc;
    rc.red = (unsigned short)(r * 257);
    rc.green = (unsigned short)(g * 257);
    rc.blue = (unsigned short)(b * 257);
    rc.alpha = 0xffff;
    return XftColorAllocValue(dpy, visual, colormap, &rc, out);
}

static void fill(int x, int y, int w, int h, XftColor *c) {
    XSetForeground(dpy, gc, c->pixel);
    XFillRectangle(dpy, backbuf, gc, x, y, (unsigned)w, (unsigned)h);
}

static void outline(int x, int y, int w, int h, XftColor *c) {
    XSetForeground(dpy, gc, c->pixel);
    XDrawRectangle(dpy, backbuf, gc, x, y, (unsigned)(w - 1), (unsigned)(h - 1));
}

static int text_width(XftFont *font, const char *s) {
    XGlyphInfo ext;
    if (!font) return 0;
    memset(&ext, 0, sizeof(ext));
    XftTextExtentsUtf8(dpy, font, (const FcChar8 *)s, (int)strlen(s), &ext);
    return ext.xOff;
}

static void text_at(XftFont *font, XftColor *c, int x, int top, const char *s) {
    if (!font || !s) return;
    XftDrawStringUtf8(xdraw, c, font, x, top + font->ascent,
                      (const FcChar8 *)s, (int)strlen(s));
}

static void text_center(XftFont *font, XftColor *c, int cx, int top,
                        const char *s) {
    int w = text_width(font, s);
    text_at(font, c, cx - w / 2, top, s);
}

static void text_right(XftFont *font, XftColor *c, int right, int top,
                       const char *s) {
    int w = text_width(font, s);
    text_at(font, c, right - w, top, s);
}

static void button(int x, int y, int w, int h, const char *label, int primary) {
    fill(x, y, w, h, primary ? &c_accent : &c_panel2);
    outline(x, y, w, h, primary ? &c_accent2 : &c_dim);
    if (primary) {
        text_center(font_head, &c_black, x + w / 2,
                    y + (h - font_head->ascent - font_head->descent) / 2, label);
    } else {
        text_center(font_head, &c_text, x + w / 2,
                    y + (h - font_head->ascent - font_head->descent) / 2, label);
    }
}

static void fmt_size(unsigned long long bytes, char *out, size_t outsz) {
    double gib = (double)bytes / (1024.0 * 1024.0 * 1024.0);
    if (gib >= 1024.0)
        snprintf(out, outsz, "%.1f TiB", gib / 1024.0);
    else if (gib >= 1.0)
        snprintf(out, outsz, "%.1f GiB", gib);
    else
        snprintf(out, outsz, "%.0f MiB", (double)bytes / (1024.0 * 1024.0));
}

static void copy_trimmed(const char *path, char *out, size_t outsz) {
    FILE *f = fopen(path, "r");
    if (!f) {
        out[0] = '\0';
        return;
    }
    if (!fgets(out, (int)outsz, f)) {
        out[0] = '\0';
    }
    fclose(f);
    size_t n = strlen(out);
    while (n > 0 && (out[n - 1] == '\n' || out[n - 1] == '\r' ||
                     out[n - 1] == ' ' || out[n - 1] == '\t')) {
        out[--n] = '\0';
    }
}

/* Never offer or write the owner's protected disks, even if they appear as
 * whole block devices. Matches the hard guard in kelp-install. */
static int is_protected_disk(const char *name) {
    return strcmp(name, "sdb") == 0 || strcmp(name, "sdc") == 0;
}

static int skip_block_name(const char *name) {
    static const char *skip_prefixes[] = {
        "loop", "ram", "zram", "sr", "fd", "dm-", "md", "nbd", "rbd",
        "mtd", "ubi", "drbd", "bcache", "mmcblk0boot", "mmcblk0rpmb"
    };
    size_t i;
    for (i = 0; i < sizeof(skip_prefixes) / sizeof(skip_prefixes[0]); i++) {
        if (strncmp(name, skip_prefixes[i], strlen(skip_prefixes[i])) == 0)
            return 1;
    }
    return 0;
}

static int disk_cmp(const void *a, const void *b) {
    const Disk *da = (const Disk *)a;
    const Disk *db = (const Disk *)b;
    return strcmp(da->name, db->name);
}

static void scan_disks(void) {
    DIR *dir = opendir("/sys/block");
    ndisks = 0;
    if (!dir) return;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL && ndisks < MAX_DISKS) {
        const char *name = ent->d_name;
        if (name[0] == '.' || skip_block_name(name) ||
            is_protected_disk(name))
            continue;
        char path[512], buf[128];
        snprintf(path, sizeof(path), "/sys/block/%s/size", name);
        copy_trimmed(path, buf, sizeof(buf));
        if (buf[0] == '\0') continue;
        errno = 0;
        unsigned long long sectors = strtoull(buf, NULL, 10);
        if (errno != 0 || sectors == 0) continue;

        Disk *d = &disks[ndisks];
        memset(d, 0, sizeof(*d));
        snprintf(d->name, sizeof(d->name), "%s", name);
        d->bytes = sectors * 512ULL;
        snprintf(path, sizeof(path), "/sys/block/%s/device/model", name);
        copy_trimmed(path, d->model, sizeof(d->model));
        if (d->model[0] == '\0') {
            snprintf(path, sizeof(path), "/sys/block/%s/device/name", name);
            copy_trimmed(path, d->model, sizeof(d->model));
        }
        if (d->model[0] == '\0') snprintf(d->model, sizeof(d->model), "%s", name);
        snprintf(path, sizeof(path), "/sys/block/%s/removable", name);
        copy_trimmed(path, buf, sizeof(buf));
        d->removable = (strcmp(buf, "1") == 0);
        ndisks++;
    }
    closedir(dir);
    if (ndisks > 1) qsort(disks, (size_t)ndisks, sizeof(disks[0]), disk_cmp);
    if (sel_disk >= ndisks) sel_disk = ndisks > 0 ? ndisks - 1 : 0;
}

static int valid_hostname(const char *s) {
    size_t n = strlen(s);
    if (n == 0 || n > 63) return 0;
    if (s[0] == '-' || s[n - 1] == '-') return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') || c == '-'))
            return 0;
    }
    return 1;
}

static int valid_user(const char *s) {
    size_t n = strlen(s);
    if (n == 0 || n > 31) return 0;
    if (strcmp(s, "root") == 0 || strcmp(s, "nobody") == 0 ||
        strcmp(s, "daemon") == 0 || strcmp(s, "bin") == 0 ||
        strcmp(s, "sys") == 0)
        return 0;
    if (!((s[0] >= 'a' && s[0] <= 'z') || s[0] == '_')) return 0;
    for (size_t i = 1; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
              c == '_' || c == '-'))
            return 0;
    }
    return 1;
}

static int try_validate(void) {
    if (ndisks == 0 || sel_disk < 0 || sel_disk >= ndisks) {
        snprintf(message, sizeof(message), "No target disk selected.");
        return 0;
    }
    if (is_protected_disk(disks[sel_disk].name)) {
        snprintf(message, sizeof(message),
                 "Refusing to touch protected disk /dev/%s.",
                 disks[sel_disk].name);
        return 0;
    }
    if (!valid_hostname(field_val[0])) {
        snprintf(message, sizeof(message),
                 "Hostname must be 1-63 letters, digits or '-'.");
        return 0;
    }
    if (!valid_user(field_val[1])) {
        snprintf(message, sizeof(message),
                 "Username must start with a lowercase letter or '_'.");
        return 0;
    }
    if (field_val[2][0] == '\0') {
        snprintf(message, sizeof(message), "Enter a password for the user.");
        return 0;
    }
    if (strcmp(field_val[2], field_val[3]) != 0) {
        snprintf(message, sizeof(message), "The user passwords do not match.");
        return 0;
    }
    if (field_val[4][0] == '\0') {
        snprintf(message, sizeof(message), "Enter a root password.");
        return 0;
    }
    message[0] = '\0';
    return 1;
}

static void write_quoted(FILE *f, const char *value) {
    fputc('"', f);
    for (const unsigned char *p = (const unsigned char *)value; *p; p++) {
        if (*p == '\\' || *p == '"') fputc('\\', f);
        fputc((int)*p, f);
    }
    fputc('"', f);
}

static int write_config(void) {
    if (ndisks == 0 || sel_disk < 0 || sel_disk >= ndisks ||
        is_protected_disk(disks[sel_disk].name)) {
        errno = EACCES;
        return -1;
    }
    snprintf(conf_path, sizeof(conf_path), "/tmp/kelp-installer-%ld.conf",
             (long)getpid());
    int fd = open(conf_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return -1;
    FILE *f = fdopen(fd, "w");
    if (!f) {
        close(fd);
        return -1;
    }
    fprintf(f, "disk=/dev/%s\n", disks[sel_disk].name);
    fputs("hostname=", f);
    write_quoted(f, field_val[0]);
    fputc('\n', f);
    fputs("root_password=", f);
    write_quoted(f, field_val[4]);
    fputc('\n', f);
    fputs("user=", f);
    write_quoted(f, field_val[1]);
    fputc('\n', f);
    fputs("user_password=", f);
    write_quoted(f, field_val[2]);
    fputc('\n', f);
    fprintf(f, "yes=true\n");
    if (fclose(f) != 0) {
        unlink(conf_path);
        return -1;
    }
    chmod(conf_path, 0600);
    return 0;
}

static void load_log_tail(void) {
    log_tail[0] = '\0';
    FILE *f = fopen(log_path, "r");
    if (!f) return;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return;
    }
    long size = ftell(f);
    if (size < 0) size = 0;
    long start = size > (long)sizeof(log_tail) - 1
                     ? size - ((long)sizeof(log_tail) - 1)
                     : 0;
    fseek(f, start, SEEK_SET);
    size_t n = fread(log_tail, 1, sizeof(log_tail) - 1, f);
    log_tail[n] = '\0';
    fclose(f);
    for (size_t i = 0; i < n; i++) {
        if (log_tail[i] == '\r') log_tail[i] = ' ';
    }
}

static void start_install(void) {
    if (write_config() != 0) {
        snprintf(message, sizeof(message), "Cannot write installer config: %s",
                 strerror(errno));
        page = PAGE_FORM;
        return;
    }
    snprintf(log_path, sizeof(log_path), "/tmp/kelp-installer-%ld.log",
             (long)getpid());
    pid_t pid = fork();
    if (pid < 0) {
        snprintf(message, sizeof(message), "Cannot start installer: %s",
                 strerror(errno));
        unlink(conf_path);
        page = PAGE_FORM;
        return;
    }
    if (pid == 0) {
        int logfd = open(log_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (logfd >= 0) {
            dup2(logfd, STDOUT_FILENO);
            dup2(logfd, STDERR_FILENO);
            if (logfd > 2) close(logfd);
        }
        int nullfd = open("/dev/null", O_RDONLY);
        if (nullfd >= 0) {
            dup2(nullfd, STDIN_FILENO);
            if (nullfd > 0) close(nullfd);
        }
        execl(INSTALLER, "kelp-install", "--config", conf_path, "--yes",
              (char *)NULL);
        _exit(127);
    }
    child_pid = pid;
    log_tail[0] = '\0';
    message[0] = '\0';
    page = PAGE_INSTALLING;
}

static void check_child(void) {
    if (child_pid <= 0) return;
    int status = 0;
    pid_t r = waitpid(child_pid, &status, WNOHANG);
    if (r != child_pid) return;
    child_pid = -1;
    unlink(conf_path);
    if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
        page = PAGE_DONE;
    } else {
        page = PAGE_FAILED;
    }
    load_log_tail();
    dirty = 1;
}

static void draw_header(const char *subtitle) {
    fill(0, 0, WIN_W, 92, &c_panel);
    fill(0, 90, WIN_W, 2, &c_accent);
    text_at(font_title, &c_accent, 32, 18, "Kelp Linux Installer");
    text_at(font_small, &c_muted, 34, 58, subtitle);
    text_right(font_small, &c_dim, WIN_W - 32, 58, "v" GUI_VERSION);
}

static void draw_log_tail(int x, int y, int w, int h) {
    fill(x, y, w, h, &c_bg);
    outline(x, y, w, h, &c_dim);
    if (log_tail[0] == '\0') {
        text_at(font_small, &c_dim, x + 14, y + 14, "No output yet.");
        return;
    }
    char copy[sizeof(log_tail)];
    snprintf(copy, sizeof(copy), "%s", log_tail);
    int line = 0;
    char *save = NULL;
    char *ln = strtok_r(copy, "\n", &save);
    int max_lines = (h - 20) / 14;
    while (ln && line < max_lines) {
        text_at(font_mono, &c_muted, x + 14, y + 14 + line * 14, ln);
        line++;
        ln = strtok_r(NULL, "\n", &save);
    }
}

static void draw_form(void) {
    char sub[160];
    snprintf(sub, sizeof(sub),
             "Install to disk from the live image  ·  Leave the USB/ISO attached until reboot");
    draw_header(sub);

    text_at(font_head, &c_accent2, DISK_X, 112, "TARGET DISK");
    if (ndisks == 0) {
        fill(DISK_X, DISK_Y, DISK_W, 80, &c_panel);
        outline(DISK_X, DISK_Y, DISK_W, 80, &c_danger);
        text_at(font_body, &c_danger, DISK_X + 14, DISK_Y + 16,
                "No usable whole disks found.");
        text_at(font_small, &c_muted, DISK_X + 14, DISK_Y + 42,
                "Attach a disk or use kelp-install on a serial console.");
    } else {
        int visible = ndisks < MAX_VISIBLE_DISKS ? ndisks : MAX_VISIBLE_DISKS;
        for (int i = 0; i < visible; i++) {
            int y = DISK_Y + i * DISK_STEP;
            int selected = (i == sel_disk);
            fill(DISK_X, y, DISK_W, DISK_H, selected ? &c_panel3 : &c_panel);
            outline(DISK_X, y, DISK_W, DISK_H,
                    selected ? &c_accent : &c_dim);
            char name[48], size[32];
            snprintf(name, sizeof(name), "/dev/%s", disks[i].name);
            fmt_size(disks[i].bytes, size, sizeof(size));
            text_at(font_head, selected ? &c_text : &c_muted,
                    DISK_X + 14, y + 6, name);
            text_right(font_small, &c_accent2, DISK_X + DISK_W - 12, y + 8,
                       size);
            char model[120];
            snprintf(model, sizeof(model), "%s%s", disks[i].model,
                     disks[i].removable ? " · removable" : "");
            text_at(font_small, &c_dim, DISK_X + 14, y + 27, model);
        }
        if (ndisks > visible) {
            char more[64];
            snprintf(more, sizeof(more), "+%d more disks (use CLI kelp-install)",
                     ndisks - visible);
            text_at(font_small, &c_dim, DISK_X, DISK_Y + visible * DISK_STEP,
                    more);
        }
    }

    text_at(font_head, &c_accent2, FIELD_X, 112, "ACCOUNT & SYSTEM");
    for (int f = 0; f < NFIELDS; f++) {
        int y = FIELD_Y + f * FIELD_STEP;
        int focused = (f == focus_field);
        text_at(font_small, focused ? &c_accent : &c_muted,
                FIELD_X, y - 20, field_labels[f]);
        fill(FIELD_X, y, FIELD_W, FIELD_H, &c_bg);
        outline(FIELD_X, y, FIELD_W, FIELD_H, focused ? &c_accent : &c_dim);
        char shown[FIELD_MAX + 1];
        size_t len = strlen(field_val[f]);
        if (field_secret[f]) {
            size_t n = len < FIELD_MAX ? len : FIELD_MAX;
            for (size_t i = 0; i < n; i++) shown[i] = '*';
            shown[n] = '\0';
        } else {
            snprintf(shown, sizeof(shown), "%s", field_val[f]);
        }
        text_at(font_body, &c_text, FIELD_X + 12, y + 7, shown);
        if (focused) {
            int cx = FIELD_X + 12 + text_width(font_body, shown) + 2;
            if (cx > FIELD_X + FIELD_W - 8) cx = FIELD_X + FIELD_W - 8;
            fill(cx, y + 7, 2, FIELD_H - 14, &c_accent);
        }
    }

    if (message[0] != '\0') {
        text_at(font_small, &c_danger, 32, 602, message);
    } else {
        text_at(font_small, &c_muted, 32, 602,
                "Tab: next field  ·  Enter: review and install  ·  Esc: quit");
    }
    text_at(font_small, &c_dim, 32, 620,
            "All data on the selected disk is erased. Root and user get separate passwords.");
    button(BTN_INSTALL_X, BTN_INSTALL_Y, BTN_INSTALL_W, BTN_INSTALL_H,
           "Install to disk", ndisks > 0);
    button(BTN_QUIT_X, BTN_QUIT_Y, BTN_QUIT_W, BTN_QUIT_H, "Quit", 0);
}

static void draw_confirm(void) {
    draw_header("Confirm the target disk before anything is written");
    fill(120, 164, 520, 326, &c_panel);
    outline(120, 164, 520, 326, &c_accent);
    text_at(font_title, &c_text, 152, 186, "Erase disk and install?");
    char line[256], size[32];
    fmt_size(disks[sel_disk].bytes, size, sizeof(size));
    snprintf(line, sizeof(line), "Target: /dev/%s  (%s)", disks[sel_disk].name,
             size);
    text_at(font_head, &c_danger, 152, 238, line);
    snprintf(line, sizeof(line), "Model: %s", disks[sel_disk].model);
    text_at(font_body, &c_muted, 152, 270, line);
    snprintf(line, sizeof(line), "Hostname: %s", field_val[0]);
    text_at(font_body, &c_muted, 152, 302, line);
    snprintf(line, sizeof(line), "User: %s (UID 1000)", field_val[1]);
    text_at(font_body, &c_muted, 152, 330, line);
    text_at(font_body, &c_text, 152, 372, "This wipes the partition table and every file");
    text_at(font_body, &c_text, 152, 396, "on the disk, then installs Limine and Kelp Linux.");
    text_at(font_small, &c_dim, 152, 438,
            "The installation takes place in this live session; reboot when it finishes.");
    button(CONF_CANCEL_X, CONF_BTN_Y, CONF_BTN_W, CONF_BTN_H, "Cancel", 0);
    button(CONF_ERASE_X, CONF_BTN_Y, CONF_BTN_W, CONF_BTN_H,
           "Erase disk & install", 1);
}

static void draw_installing(void) {
    static const char spin[] = "|/-\\";
    char sub[160];
    snprintf(sub, sizeof(sub), "Writing /dev/%s — copying the live rootfs and installing Limine",
             disks[sel_disk].name);
    draw_header(sub);
    char title[128];
    snprintf(title, sizeof(title), "Installing Kelp Linux  %c",
             spin[(int)(time(NULL) % 4)]);
    text_at(font_title, &c_accent, 32, 120, title);
    text_at(font_small, &c_muted, 32, 162,
            "Partitioning, formatting, copying files, accounts and bootloader. This can take a few minutes.");
    draw_log_tail(32, 196, 696, 442);
    text_at(font_small, &c_dim, 32, 658,
            "Do not remove the USB/ISO or power off the machine while writing.");
}

static void draw_result(void) {
    int ok = (page == PAGE_DONE);
    draw_header(ok ? "Kelp Linux is installed on your disk"
                   : "The installer reported an error");
    fill(120, 132, 520, 522, &c_panel);
    outline(120, 132, 520, 522, ok ? &c_ok : &c_danger);
    text_at(font_title, ok ? &c_ok : &c_danger, 152, 156,
            ok ? "Installation complete" : "Installation failed");
    char line[256];
    if (ok) {
        snprintf(line, sizeof(line), "Kelp Linux was installed to /dev/%s.",
                 disks[sel_disk].name);
    } else {
        snprintf(line, sizeof(line), "kelp-install exited with an error.");
    }
    text_at(font_body, ok ? &c_text : &c_muted, 152, 204, line);
    if (ok) {
        text_at(font_small, &c_muted, 152, 234,
                "Remove the installation media, then reboot into the installed system.");
        text_at(font_small, &c_dim, 152, 258,
                "The installed system keeps this Kelp WM desktop and account setup.");
    }
    draw_log_tail(152, 288, 456, 246);
    if (ok) {
        button(408, 566, 190, 44, "Reboot now", 1);
        button(280, 566, 112, 44, "Close", 0);
    } else {
        button(460, 566, 138, 44, "Back", 1);
        button(330, 566, 112, 44, "Close", 0);
    }
}

static void render(void) {
    fill(0, 0, WIN_W, WIN_H, &c_bg);
    switch (page) {
    case PAGE_FORM: draw_form(); break;
    case PAGE_CONFIRM: draw_confirm(); break;
    case PAGE_INSTALLING: draw_installing(); break;
    case PAGE_DONE:
    case PAGE_FAILED: draw_result(); break;
    }
    XCopyArea(dpy, backbuf, win, gc, 0, 0, WIN_W, WIN_H, 0, 0);
    XFlush(dpy);
}

static void reboot_now(void) {
    pid_t p = fork();
    if (p == 0) {
        execl("/sbin/reboot", "reboot", (char *)NULL);
        execl("/bin/busybox", "busybox", "reboot", (char *)NULL);
        _exit(1);
    }
    running = 0;
}

static void start_confirm(void) {
    if (!try_validate()) {
        dirty = 1;
        return;
    }
    page = PAGE_CONFIRM;
    dirty = 1;
}

static void key_press(XKeyEvent *ke) {
    char buf[16];
    KeySym ks = NoSymbol;
    int n = XLookupString(ke, buf, sizeof(buf), &ks, NULL);
    if (page == PAGE_FORM) {
        if (ks == XK_Escape) {
            running = 0;
        } else if (ks == XK_Tab || ks == XK_ISO_Left_Tab) {
            int delta = (ke->state & ShiftMask) ? -1 : 1;
            focus_field = (focus_field + delta + NFIELDS) % NFIELDS;
            dirty = 1;
        } else if (ks == XK_BackSpace) {
            size_t len = strlen(field_val[focus_field]);
            if (len > 0) field_val[focus_field][len - 1] = '\0';
            dirty = 1;
        } else if (ks == XK_Return || ks == XK_KP_Enter) {
            start_confirm();
        } else if (n > 0) {
            unsigned char c = (unsigned char)buf[0];
            if (c >= 32 && c < 127) {
                size_t len = strlen(field_val[focus_field]);
                if (len < FIELD_MAX) {
                    field_val[focus_field][len] = (char)c;
                    field_val[focus_field][len + 1] = '\0';
                }
                dirty = 1;
            }
        }
    } else if (page == PAGE_CONFIRM) {
        if (ks == XK_Escape) {
            page = PAGE_FORM;
            dirty = 1;
        } else if (ks == XK_Return || ks == XK_KP_Enter) {
            start_install();
            dirty = 1;
        }
    } else if (page == PAGE_DONE) {
        if (ks == XK_Return || ks == XK_KP_Enter) {
            reboot_now();
        } else if (ks == XK_Escape) {
            running = 0;
        }
    } else if (page == PAGE_FAILED) {
        if (ks == XK_Return || ks == XK_KP_Enter || ks == XK_Escape) {
            page = PAGE_FORM;
            dirty = 1;
        }
    }
}

static void button_press(XButtonEvent *be) {
    if (be->button != Button1) return;
    int x = be->x;
    int y = be->y;
    if (page == PAGE_FORM) {
        int visible = ndisks < MAX_VISIBLE_DISKS ? ndisks : MAX_VISIBLE_DISKS;
        for (int i = 0; i < visible; i++) {
            if (inside(x, y, DISK_X, DISK_Y + i * DISK_STEP, DISK_W, DISK_H)) {
                sel_disk = i;
                message[0] = '\0';
                dirty = 1;
                return;
            }
        }
        for (int f = 0; f < NFIELDS; f++) {
            if (inside(x, y, FIELD_X, FIELD_Y + f * FIELD_STEP, FIELD_W,
                       FIELD_H)) {
                focus_field = f;
                dirty = 1;
                return;
            }
        }
        if (inside(x, y, BTN_INSTALL_X, BTN_INSTALL_Y, BTN_INSTALL_W,
                   BTN_INSTALL_H)) {
            if (ndisks > 0)
                start_confirm();
            else
                dirty = 1;
            return;
        }
        if (inside(x, y, BTN_QUIT_X, BTN_QUIT_Y, BTN_QUIT_W, BTN_QUIT_H)) {
            running = 0;
            return;
        }
    } else if (page == PAGE_CONFIRM) {
        if (inside(x, y, CONF_CANCEL_X, CONF_BTN_Y, CONF_BTN_W, CONF_BTN_H)) {
            page = PAGE_FORM;
            dirty = 1;
        } else if (inside(x, y, CONF_ERASE_X, CONF_BTN_Y, CONF_BTN_W,
                          CONF_BTN_H)) {
            start_install();
            dirty = 1;
        }
    } else if (page == PAGE_DONE) {
        if (inside(x, y, 408, 566, 190, 44)) {
            reboot_now();
        } else if (inside(x, y, 280, 566, 112, 44)) {
            running = 0;
        }
    } else if (page == PAGE_FAILED) {
        if (inside(x, y, 460, 566, 138, 44)) {
            page = PAGE_FORM;
            dirty = 1;
        } else if (inside(x, y, 330, 566, 112, 44)) {
            running = 0;
        }
    }
}

static void handle_event(XEvent *ev) {
    switch (ev->type) {
    case Expose:
        if (ev->xexpose.count == 0) dirty = 1;
        break;
    case KeyPress:
        key_press(&ev->xkey);
        break;
    case ButtonPress:
        button_press(&ev->xbutton);
        break;
    case ClientMessage:
        if ((Atom)ev->xclient.data.l[0] == wm_delete &&
            page != PAGE_INSTALLING)
            running = 0;
        break;
    default:
        break;
    }
}

static int open_resources(void) {
    dpy = XOpenDisplay(NULL);
    if (!dpy) {
        fprintf(stderr,
                "kelp-install-gui: cannot open X display (use --help, or run kelp-install on a console)\n");
        return -1;
    }
    screen_no = DefaultScreen(dpy);
    visual = DefaultVisual(dpy, screen_no);
    colormap = DefaultColormap(dpy, screen_no);
    screen_w = DisplayWidth(dpy, screen_no);
    screen_h = DisplayHeight(dpy, screen_no);

    if (!alloc_color(&c_bg, 7, 20, 15) ||
        !alloc_color(&c_panel, 11, 30, 24) ||
        !alloc_color(&c_panel2, 16, 46, 37) ||
        !alloc_color(&c_panel3, 26, 78, 58) ||
        !alloc_color(&c_accent, 46, 207, 139) ||
        !alloc_color(&c_accent2, 94, 234, 212) ||
        !alloc_color(&c_text, 230, 247, 241) ||
        !alloc_color(&c_muted, 154, 217, 194) ||
        !alloc_color(&c_dim, 92, 122, 111) ||
        !alloc_color(&c_danger, 255, 120, 120) ||
        !alloc_color(&c_ok, 94, 226, 168) ||
        !alloc_color(&c_black, 5, 16, 12)) {
        fprintf(stderr, "kelp-install-gui: cannot allocate Xft colours\n");
        return -1;
    }

    int wx = screen_w > WIN_W ? (screen_w - WIN_W) / 2 : 0;
    int wy = screen_h > WIN_H ? (screen_h - WIN_H) / 2 : 0;
    win = XCreateSimpleWindow(dpy, RootWindow(dpy, screen_no), wx, wy,
                              WIN_W, WIN_H, 0, c_accent.pixel, c_bg.pixel);
    if (!win) {
        fprintf(stderr, "kelp-install-gui: cannot create X window\n");
        return -1;
    }
    XStoreName(dpy, win, "Kelp Linux Installer");
    XClassHint hint;
    hint.res_name = (char *)"kelp-install-gui";
    hint.res_class = (char *)"KelpInstaller";
    XSetClassHint(dpy, win, &hint);
    wm_delete = XInternAtom(dpy, "WM_DELETE_WINDOW", False);
    XSetWMProtocols(dpy, win, &wm_delete, 1);
    XSelectInput(dpy, win,
                 ExposureMask | KeyPressMask | ButtonPressMask |
                     StructureNotifyMask);

    gc = XCreateGC(dpy, win, 0, NULL);
    backbuf = XCreatePixmap(dpy, win, WIN_W, WIN_H,
                            (unsigned)DefaultDepth(dpy, screen_no));
    xdraw = XftDrawCreate(dpy, backbuf, visual, colormap);

    font_title = XftFontOpenName(dpy, screen_no, "DejaVu Sans:size=20:bold");
    font_head = XftFontOpenName(dpy, screen_no, "DejaVu Sans:size=11:bold");
    font_body = XftFontOpenName(dpy, screen_no, "DejaVu Sans:size=11");
    font_small = XftFontOpenName(dpy, screen_no, "DejaVu Sans:size=9");
    font_mono = XftFontOpenName(dpy, screen_no,
                                "DejaVu Sans Mono:size=9");
    if (!font_title || !font_head || !font_body || !font_small || !font_mono) {
        fprintf(stderr, "kelp-install-gui: cannot load DejaVu fonts\n");
        return -1;
    }

    XMapWindow(dpy, win);
    XFlush(dpy);
    return 0;
}

static void print_help(void) {
    printf(
        "kelp-install-gui — graphical front end for the Kelp disk installer\n"
        "\n"
        "Usage: kelp-install-gui [--list-disks]\n"
        "\n"
        "Starts an X11 installer window (run from Kelp WM with Super+i or the\n"
        "menu entry \"Install Kelp to disk\"). Selecting a disk and account\n"
        "details then Erase disk & install runs /usr/bin/kelp-install with a\n"
        "temporary mode-0600 config file. All data on the selected disk is\n"
        "erased. For serial/headless installs use kelp-install directly.\n"
        "\n"
        "Keys: Tab/Shift+Tab next field · Enter review/install · Esc quit\n"
        "      --list-disks  print detected whole disks and exit\n"
        "  -h, --help        show this help\n"
        "  -V, --version     show version\n");
}

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            print_help();
            return 0;
        }
        if (strcmp(argv[i], "--version") == 0 || strcmp(argv[i], "-V") == 0) {
            printf("kelp-install-gui %s\n", GUI_VERSION);
            return 0;
        }
        if (strcmp(argv[i], "--list-disks") == 0) {
            scan_disks();
            for (int j = 0; j < ndisks; j++) {
                char size[32];
                fmt_size(disks[j].bytes, size, sizeof(size));
                printf("/dev/%s\t%s\t%s%s\n", disks[j].name, size,
                       disks[j].model, disks[j].removable ? "\tremovable" : "");
            }
            return 0;
        }
        fprintf(stderr, "kelp-install-gui: unknown option '%s' (try --help)\n",
                argv[i]);
        return 2;
    }

    scan_disks();
    snprintf(field_val[0], sizeof(field_val[0]), "kelp");
    snprintf(field_val[1], sizeof(field_val[1]), "kelp");
    focus_field = 0;
    message[0] = '\0';

    if (open_resources() != 0) return 1;

    while (running) {
        while (XPending(dpy)) {
            XEvent ev;
            XNextEvent(dpy, &ev);
            handle_event(&ev);
            if (!running) break;
        }
        if (!running) break;
        if (page == PAGE_INSTALLING) check_child();
        if (dirty || page == PAGE_INSTALLING) {
            render();
            dirty = 0;
        }
        if (!running) break;
        int fd = ConnectionNumber(dpy);
        fd_set fds;
        FD_ZERO(&fds);
        FD_SET(fd, &fds);
        if (page == PAGE_INSTALLING) {
            struct timeval tv;
            tv.tv_sec = 0;
            tv.tv_usec = 150000;
            select(fd + 1, &fds, NULL, NULL, &tv);
        } else {
            select(fd + 1, &fds, NULL, NULL, NULL);
        }
    }

    /* If the UI exits while an install is still running, keep its temp
     * config in place until the child finishes; check_child() removes it. */
    return 0;
}

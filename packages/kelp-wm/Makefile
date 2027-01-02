# Kelp WM — stripped, pure-X11 IceWM 4.2.0 fork.
# Build with the target cross compiler, e.g.
#   make CXX=x86_64-linux-gnu-g++ CXXFLAGS="-O2 -I$DEPS/usr/include" \
#        LDFLAGS="-L$DEPS/usr/lib" LDLIBS="-lX11 -lXext -lXpm"
CXX ?= g++
CXXFLAGS ?= -O2 -pipe
CXXFLAGS += -std=gnu++17 -pthread -Wall -Wextra -Wno-unused-parameter \
            -Wno-missing-field-initializers -D_FILE_OFFSET_BITS=64 \
            -D_GNU_SOURCE -DHAVE_CONFIG_H -Isrc -include config.h
LDLIBS ?= -lX11 -lXext -lXpm

BUILDDIR ?= build
SRCS := $(sort $(wildcard src/*.cc))
OBJS := $(patsubst src/%.cc,$(BUILDDIR)/%.o,$(SRCS))
DEPS := $(OBJS:.o=.d)

all: kelp-wm

kelp-wm: $(OBJS)
	$(CXX) $(CXXFLAGS) $(LDFLAGS) -o $@ $(OBJS) $(LDLIBS)

$(BUILDDIR)/%.o: src/%.cc | $(BUILDDIR)
	$(CXX) $(CXXFLAGS) -MMD -MP -c $< -o $@

$(BUILDDIR):
	mkdir -p $(BUILDDIR)

clean:
	rm -rf $(BUILDDIR) kelp-wm

.PHONY: all clean
-include $(DEPS)

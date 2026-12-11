#!/usr/bin/env perl
# Copyright 2026 Google LLC

use strict;
use warnings;
require Alien::libggml;

my $install_type = Alien::libggml->install_type // 'unknown';
my $version      = Alien::libggml->version      // 'unknown';
my $cflags       = Alien::libggml->cflags       // '';
my $libs         = Alien::libggml->libs         // '';
my @dynamic_libs = Alien::libggml->dynamic_libs;

print 'Alien::libggml installation details:', "\n";
print '  install_type : ', $install_type, "\n";
print '  version      : ', $version,      "\n";
print '  cflags       : ', $cflags,       "\n";
print '  libs         : ', $libs,         "\n";
print '  dynamic_libs : ', (@dynamic_libs ? join(', ', @dynamic_libs) : '(none)'), "\n";

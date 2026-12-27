use strict;
use warnings;
our $VERSION = '0.149';
BEGIN {
    $ENV{PACKAGE_STASH_IMPLEMENTATION} ||= 'PP';
    $ENV{MOO_XS_DISABLE} ||= '1';
    $ENV{TEMPLATE_STASH} ||= 'pureperl';
    eval {
        require Template::Config;
        $Template::Config::STASH = 'Template::Stash';
    };
}
BEGIN { unshift @INC, "$ENV{HOME}/perl5/lib/perl5" if $ENV{HOME} && -d "$ENV{HOME}/perl5/lib/perl5"; }
use lib 'local/lib';
use lib 'xlib';
use ExtUtils::MakeMaker;
use Config;
use File::Spec;
use File::Find;
use ExtUtils::Embed;
use JSON::PP qw(decode_json);
eval { require Template; };
use Sideload::Build::FileLists qw(
    get_upb_c_files
    get_utf8_c_files
    get_generated_c_files
    get_xs_helper_c_files
);

# --- Path Macros ---
use Cwd qw(abs_path getcwd);
my $cwd = getcwd();

# --- Dev Environment Detection & Sourcing ---
# We detect dev mode relative to the current 'perl/' directory
my $is_google3_dev = (-f 'maint/generate_xs.pl' && -d '../../upb');
my $is_dev = (-f 'maint/generate_xs.pl' && (-d '../upb' || $is_google3_dev));
our $is_darwin = $^O eq 'darwin';
our $is_linux  = $^O eq 'linux';
our $is_win32  = $^O eq 'MSWin32';
our $num_cores = 1;
if ($is_linux) {
    $num_cores = qx(nproc 2>/dev/null) || 1;
} elsif ($is_darwin) {
    $num_cores = qx(sysctl -n hw.ncpu 2>/dev/null) || 1;
} elsif ($is_win32) {
    $num_cores = $ENV{NUMBER_OF_PROCESSORS} || 1;
}
chomp($num_cores);
$num_cores = int($num_cores) || 1;

my $perl = $ENV{PERL} || $^X;

if (!-d 'vendor') {
    if (-d '../upb' || -d '../../upb') {
        print "vendor/ directory is missing. Bootstrapping upb...\n";
        system($^X, 'maint/vendor_upb.pl') == 0 or die "Failed to bootstrap upb: $!";
    } elsif (-d '.git' || -d '../.git') {
        print "vendor/ directory missing. Restoring from git...\n";
        system('git', 'checkout', '--', 'vendor/');
    }
}

if ($is_dev) {
    print "Development environment detected.\n";
    if ($is_google3_dev) {
        print "Google3 dev environment detected. Sourcing from sibling directories.\n";
    }
    
    # 0. Ensure the protoc symlink points to the correct compiler plugin source
    my $symlink_name = 'protoc';
    my $target_dir = $is_google3_dev ? '../compiler/perl' : '../src/google/protobuf/compiler/perl';
    my $abs_target_dir = File::Spec->rel2abs($target_dir);

    if (-e $symlink_name && ! -l $symlink_name) {
        warn "WARNING: $symlink_name exists but is a physical directory/file, not a symlink! Please remove it manually if you want to use the dev symlink.\n";
    } elsif (eval { symlink('', ''); 1 }) {
        if (-l $symlink_name) {
            my $current_target = readlink($symlink_name);
            if (!$current_target || $current_target ne $abs_target_dir) {
                print "Correcting symlink $symlink_name (points to " . ($current_target || 'nothing') . ", should point to $abs_target_dir)...\n";
                unlink $symlink_name or die "Failed to remove old symlink $symlink_name: $!";
                symlink($abs_target_dir, $symlink_name) or die "Failed to create symlink $symlink_name -> $abs_target_dir: $!";
            }
        } else {
            print "Creating symlink $symlink_name -> $abs_target_dir...\n";
            symlink($abs_target_dir, $symlink_name) or die "Failed to create symlink $symlink_name -> $abs_target_dir: $!";
        }
    } else {
        warn "WARNING: symlink() is not supported on this platform. You may need to manually map $target_dir to $symlink_name.\n";
    }
    
    # 1. Reassemble Protobuf.xs from fragments
    print "Reassembling Protobuf.xs...\n";
    system($perl, 'maint/generate_xs.pl') == 0 or die "Failed to run generate_xs.pl: $!";

    # 2. Update the local vendor directory with core components (skipped when using system libupb-dev)
    unless ($ENV{PROTOBUF_USE_SYSTEM_UPB} || -f 'vendor/upb/mem/arena.h') {
        print "vendor/upb headers missing. Rebuilding vendor/ directory...\n";
        if (-f 'maint/vendor_upb.pl') {
            system($perl, 'maint/vendor_upb.pl');
        }
        if (!-f 'vendor/upb/mem/arena.h') {
            system('git', 'submodule', 'update', '--init', '--recursive');
        }
    }

    # 3. Clean and regenerate MANIFEST from scratch to remove dead references
    require ExtUtils::Manifest;
    print "Regenerating MANIFEST...\n";
    unlink 'MANIFEST';
    ExtUtils::Manifest::mkmanifest();
} elsif (!-f 'Protobuf.xs' && -f 'maint/generate_xs.pl') {
    print "Generating Protobuf.xs from .xs.part fragments...\n";
    system($perl, 'maint/generate_xs.pl') == 0 or die "Failed to run generate_xs.pl: $!";
}
# --- End Dev Environment Automation ---

# Now that vendor/ is guaranteed to exist on disk (either because it was already there,
# or because we just generated it above), we ALWAYS define the project root as 'vendor'
# for the build phase. This ensures we compile entirely against clean, stripped headers
# and avoid any header shadowing (e.g., endian.h) or Google3 include prefix issues.
our $project_root = -d 'vendor' ? 'vendor' : '.';
our $using_vendor = ($project_root eq 'vendor');

our $upb_dir = File::Spec->catdir($project_root, 'upb');
our $upb_generator_dir = File::Spec->catdir($project_root, 'upb_generator');
our $src_dir = File::Spec->catdir($project_root, 'src');
our $third_party_dir = File::Spec->catdir($project_root, 'third_party');
our $libcoro_dir = File::Spec->catdir($project_root, 'libcoro');

# --- Create Google3-style import mapping for public builds ---
# test.proto imports "third_party/protobuf/test_messages_proto2.proto".
# In the public build, this file is located at 'vendor/src/google/protobuf/test_messages_proto2.proto'.
# We dynamically create 'vendor/third_party/protobuf/' and symlink/copy the file there
# so that protoc (running with --proto_path=vendor) can resolve the import.
my $vendor_dir = 'vendor';
if (-d $vendor_dir) {
    my $target_dir = File::Spec->catdir($vendor_dir, 'third_party', 'protobuf');
    my $source_file = File::Spec->catfile($vendor_dir, 'src', 'google', 'protobuf', 'test_messages_proto2.proto');

    if (-f $source_file) {
        print "Creating Google3-style import mapping for test messages...\n";
        require File::Path;
        File::Path::make_path($target_dir) unless -d $target_dir;

        my $target_file = File::Spec->catfile($target_dir, 'test_messages_proto2.proto');
        my $abs_source_file = File::Spec->rel2abs($source_file);
        if (!-f $target_file) {
            # Try symlink first, fall back to copy (for Windows compatibility)
            eval { symlink($abs_source_file, $target_file) }
                or do {
                    require File::Copy;
                    File::Copy::copy($source_file, $target_file) or warn "Failed to copy proto file: $!";
                };
        }
    }
}

if (!$is_google3_dev) {
    print "Creating Google3-compatibility symlinks for C++ plugin...\n";
    my $legacy_symlink = 'third_party/protobuf/perl';
    if (-l $legacy_symlink) {
        print "Removing legacy circular symlink $legacy_symlink...\n";
        unlink $legacy_symlink or warn "Failed to remove $legacy_symlink: $!";
    }

    require File::Path;
    File::Path::make_path('third_party/protobuf/perl') unless -d 'third_party/protobuf/perl';

    my $symlink_target = 'third_party/protobuf/perl/protoc';
    if (-d $symlink_target && ! -l $symlink_target) {
        File::Path::remove_tree($symlink_target);
    } elsif (-e $symlink_target || -l $symlink_target) {
        unlink $symlink_target;
    }

    my $abs_protoc_dir = File::Spec->rel2abs('protoc');
    print "Copying directory 'protoc' -> '$symlink_target' to avoid symlinks...\n";
    require File::Copy;
    File::Path::make_path($symlink_target) unless -d $symlink_target;
            use File::Find qw(find);
            find({
                wanted => sub {
                    my $src = $File::Find::name;
                    my $rel = File::Spec->abs2rel($src, 'protoc');
                    return if $rel eq '.';
                    my $dest = File::Spec->catfile($symlink_target, $rel);
                    if (-d $src) {
                        File::Path::make_path($dest) unless -d $dest;
                    } elsif (-f $src) {
                        File::Copy::copy($src, $dest);
                    }
                },
                no_chdir => 1
            }, 'protoc');
}

our $bazel_gen_include = $is_google3_dev
    ? File::Spec->catdir($upb_dir, "upb", "reflection", "stage0")
    : File::Spec->catdir($upb_dir, "reflection", "stage0");
our $cmake_gen_include = $is_google3_dev
    ? File::Spec->catdir($upb_dir, "upb", "reflection", "cmake")
    : File::Spec->catdir($upb_dir, "reflection", "cmake");

our $our_protoc_path = 'protoc';
if ($is_win32) {
    $our_protoc_path = 'cmd /c protoc';
} elsif ($is_darwin) {
    if (-x '/opt/homebrew/bin/protoc') {
        $our_protoc_path = '/opt/homebrew/bin/protoc';
    } elsif (-x '/usr/local/bin/protoc') {
        $our_protoc_path = '/usr/local/bin/protoc';
    }
}
print "Auto-detected protoc path: $our_protoc_path\n";
our $has_protoc = 0;
if ($ENV{PROTOBUF_NO_PROTOC}) {
    warn "WARNING: PROTOBUF_NO_PROTOC=1 set; using pre-built t/fixtures/*.bin descriptors and skipping protoc codegen tests.\n";
} else {
    my $pv = `$our_protoc_path --version 2>&1`;
    if ($? == 0 && defined $pv && $pv =~ /libprotoc/i) {
        $has_protoc = 1;
    } else {
        warn "WARNING: protoc not found; using pre-built t/fixtures/*.bin descriptors and skipping protoc codegen tests (install protobuf-compiler / brew install protobuf / choco install protoc to enable them).\n";
    }
}
# --- End Path Macros ---
# --- End Dev Environment Automation ---



# Template Toolkit helper function
my $tt;
sub _render_tt {
    my ($block_name, $vars) = @_;
    $vars ||= {};
    $vars->{PROTOC} ||= $our_protoc_path;
    $vars->{has_protoc} = $has_protoc unless exists $vars->{has_protoc};
    $vars->{is_win32} = $is_win32;
    $vars->{is_darwin} = $is_darwin;
    if (!$tt) {
        $ENV{TEMPLATE_STASH} = 'pureperl';
        require Template;
        Template->import() if Template->can('import');
        $tt = Template->new({
            INCLUDE_PATH => [ 'inc/templates' ],
            PRE_PROCESS  => 'makefile.tt',
            PRE_CHOMP    => 0,
            POST_CHOMP   => 0,
            TRIM         => 0,
        });
        if (!$tt) {
            die "Failed to instantiate Template Toolkit: " . (Template->error() || 'unknown error');
        }
    }
    my $output = '';
    my $template_string = "[% PROCESS $block_name %]";
    if (!$tt->process(\$template_string, $vars, \$output)) {
        die "Template processing failed for block $block_name: " . $tt->error();
    }
    return $output;
}

sub _get_sanitizer_flags {
    my $asan_flags = $ENV{USE_ASAN} ? "-fsanitize=address" : "";
    my $ubsan_flags = $ENV{USE_UBSAN} ? "-fsanitize=undefined" : "";
    my $msan_flags = $ENV{USE_MSAN} ? "-fsanitize=memory" : "";
    my $tsan_flags = $ENV{USE_TSAN} ? "-fsanitize=thread" : "";
    return join(" ", grep { $_ } $asan_flags, $ubsan_flags, $msan_flags, $tsan_flags);
}

my $sanitizer_flags = _get_sanitizer_flags();

# Attempt to generate ppport.h
eval { require Devel::PPPort; };
if (!$@) {
    warn "Generating ppport.h ...$/";
    if (!Devel::PPPort::WriteFile('ppport.h')) {
        warn "Failed to generate ppport.h: $!";
    }
} else {
    warn main::_render_tt('devel_ppport_warning', {});
}

# Probe for system libupb-dev (and utf8_range) before falling back to vendored sources.
# Set PROTOBUF_USE_SYSTEM_UPB=1 to require system upb, or PROTOBUF_USE_VENDORED_UPB=1 to force vendored.
our $use_system_upb    = 0;
our $system_upb_cflags = '';
our $system_upb_libs   = '';

sub _probe_system_upb {
    return (0, '', '') if $ENV{PROTOBUF_USE_VENDORED_UPB};
    return (0, '', '') if $^O eq 'darwin' && !$ENV{PROTOBUF_USE_SYSTEM_UPB};

    my $force = $ENV{PROTOBUF_USE_SYSTEM_UPB} ? 1 : 0;
    my ($cflags, $libs) = ('', '');

    if (system('pkg-config --atleast-version=36.0 upb 2>/dev/null') == 0) {
        $cflags = `pkg-config --cflags upb 2>/dev/null` // '';
        $libs   = `pkg-config --libs upb 2>/dev/null`   // '';
        chomp($cflags, $libs);
        if (system('pkg-config --exists utf8_range 2>/dev/null') == 0) {
            my $uc = `pkg-config --cflags utf8_range 2>/dev/null` // '';
            my $ul = `pkg-config --libs utf8_range 2>/dev/null`   // '';
            chomp($uc, $ul);
            $cflags .= " $uc" if length $uc;
            $libs   .= " $ul" if length $ul;
        }
        my @inc_dirs = ($cflags =~ /-I(\S+)/g);
        my $has_minitable_hdr = grep { -f "$_/google/protobuf/descriptor.upb_minitable.h" } @inc_dirs;
        return (1, $cflags, $libs) if length $libs && $has_minitable_hdr;
    }

    # Header + library fallback probe (e.g. Debian sid libupb-dev without upb.pc)
    my $has_hdr = (-f '/usr/include/upb/mem/arena.h' || -f '/usr/local/include/upb/mem/arena.h');
    my $has_lib = scalar(glob('/usr/lib/*/libupb.so* /usr/lib/*/libupb.a /usr/lib/libupb.so* /usr/local/lib/libupb.*'));
    if ($has_hdr && $has_lib) {
        $libs = '-lupb';
        my $has_utf8 = scalar(glob('/usr/lib/*/libutf8_range.* /usr/lib/libutf8_range.* /usr/local/lib/libutf8_range.*'));
        $libs .= ' -lutf8_range' if $has_utf8;
        return (1, $cflags, $libs);
    }

    die "PROTOBUF_USE_SYSTEM_UPB=1 set, but system libupb-dev headers/libraries were not found\n" if $force;
    return (0, '', '');
}

($use_system_upb, $system_upb_cflags, $system_upb_libs) = _probe_system_upb();
if ($use_system_upb) {
    print "Using system libupb-dev (cflags='$system_upb_cflags', libs='$system_upb_libs')\n";
} else {
    print "Using vendored upb and utf8_range sources\n";
}

# Define your common C source files relative to perl/
my @UPB_C_FILES       = $use_system_upb ? () : get_upb_c_files($project_root, $is_google3_dev);
my @UTF8_C_FILES      = $use_system_upb ? () : get_utf8_c_files($project_root);
my @GENERATED_C_FILES = $use_system_upb ? () : get_generated_c_files($project_root, $is_google3_dev);
my @XS_HELPER_C_FILES = get_xs_helper_c_files($project_root);

my @COMMON_C_FILES = (@UPB_C_FILES, @UTF8_C_FILES, @GENERATED_C_FILES, @XS_HELPER_C_FILES);

# Pure UPB object files for the protoc plugin (no Perl dependencies)
my @PURE_UPB_O_FILES = grep { $_ !~ /plugin\.upb/ } map {
    my $o = $_;
    $o =~ s{^\Q$project_root\E[\\/]}{};
    $o =~ s/\.cc?$/$Config{obj_ext}/;
    $o;
} (@UPB_C_FILES, @UTF8_C_FILES, @GENERATED_C_FILES);
my $PURE_UPB_O_STRING = join(' ', @PURE_UPB_O_FILES);

# Mangle object file names to avoid collisions and place them in the current dir (perl/)
my @COMMON_O_FILES = map {
    my $o = $_;
    $o =~ s{^\Q$project_root\E[\\/]}{}; # Remove the relative root prefix
    $o =~ s/\.cc?$/$Config{obj_ext}/;
    $o;
} @COMMON_C_FILES;

our $extlib_ext = $is_darwin ? 'dylib' : ($is_win32 ? 'dll' : '$(DLEXT)');
my $COMMON_LIB = "libprotobufperl.$extlib_ext";
my $COMMON_O_STRING = join(' ', @COMMON_O_FILES);

my @COMMON_FILES_PAIRS;
for my $i (0 .. $#COMMON_C_FILES) {
    push @COMMON_FILES_PAIRS, { c => $COMMON_C_FILES[$i], o => $COMMON_O_FILES[$i] };
}

# Subroutines to override MakeMaker behavior must be defined before WriteMakefile

sub _get_adjusted_embed_flags {
    use ExtUtils::Embed;
    use File::Spec;
    use Config;

    my $embed_cflags = ExtUtils::Embed::ccopts(); # CC flags for embedding
    my $embed_ldflags = ExtUtils::Embed::ldopts(); # LD flags for embedding

    # Remove potential newlines
    chomp $embed_cflags;
    chomp $embed_ldflags;

    # Dynamic shared/static libperl resolution for non-system perls (perlbrew, plenv, custom prefixes)
    # and non-x86_64 architectures
    my $libperl = $Config{libperl};
    my $so = $Config{so} || 'so';
    my $useshrplib = $Config{useshrplib} || '';

    if ($useshrplib eq 'true' || $useshrplib eq 'define' || $useshrplib eq '1') {
        my $shared_libperl = $libperl;
        $shared_libperl =~ s/\.a$/.$so/i;
        my @search_dirs = (
            File::Spec->catdir($Config{archlibexp}, 'CORE'),
            split(' ', $Config{shrlibpth} || ''),
            split(' ', $Config{libpth} || ''),
        );
        my $found_shared;
        for my $dir (@search_dirs) {
            next unless $dir && -d $dir;
            my $full = File::Spec->catfile($dir, $shared_libperl);
            if (-f $full) {
                $found_shared = $full;
                last;
            }
        }
        if ($found_shared) {
            $embed_ldflags =~ s{-lperl}{$found_shared}g;
        }
    } else {
        my $core_libperl = File::Spec->catfile($Config{archlibexp}, 'CORE', $libperl);
        if (-f $core_libperl) {
            $embed_ldflags =~ s{-lperl}{$core_libperl}g;
        }
    }

    return ($embed_cflags, $embed_ldflags);
}

# Rules to build the static library and its object files
sub MY::postamble {
    my $self = shift;
    use Config;
    use File::Spec;
    use JSON::PP qw(decode_json);
    use Path::Tiny;

    my ($embed_cflags, $embed_ldflags) = main::_get_adjusted_embed_flags();

    # Common library build rules
    print "MY::postamble: is_google3_dev = ", ($is_google3_dev ? "TRUE" : "FALSE"), "\n";
    print "MY::postamble: bazel_gen_include = $bazel_gen_include\n";
    print "MY::postamble: cmake_gen_include = $cmake_gen_include\n";
    my $common_o_string = $COMMON_O_STRING;
    my $common_lib = $COMMON_LIB;
    my $file_pairs = \@COMMON_FILES_PAIRS;

    my $cxx = $main::is_win32 ? 'g++' : ($ENV{CXX} || 'g++');
    my $make_frag = "CXX = $cxx\n\n";
    $make_frag .= main::_render_tt('common_lib_def', { COMMON_LIB => $common_lib });
    $make_frag .= $/;



    my %done_o;
    my @obj_rules;
    # .... OBJECT FILE RULES for libprotobufperl.a ....
    foreach my $pair (@$file_pairs) {
        my $c_file = $pair->{c};
        my $o_file = $pair->{o};
        next if $done_o{$o_file}++;
        my $compiler = '$(CC)';
        # Using global $cmake_gen_include (full minitables for Edition 2026 / json_enumvalue_options)
        my $base_flags = "-I. -I$project_root -I$upb_dir -I$src_dir -I$third_party_dir -I" . File::Spec->catdir($third_party_dir, 'utf8_range') . " -I$cmake_gen_include";
        $base_flags =~ s{\\}{/}g if $main::is_win32;

        my $cflags = "";
        my $pic_flags = "-fPIC " . ($Config{cccdlflags} // '');
        if ($c_file =~ /\.cc$/) {
            $compiler = '$(CXX)';
            $cflags = "$pic_flags -Wno-error=attributes -I" . File::Spec->catdir($third_party_dir, 'abseil-cpp');
        } else {
            $cflags = "$pic_flags -D_GNU_SOURCE -Werror=incompatible-pointer-types -Wno-error=attributes -std=c99 -Wall -Wstrict-prototypes";
        }
        push @obj_rules, main::_render_tt('common_obj_rule', {
            c => $c_file,
            o => $o_file,
            compiler => $compiler,
            cflags => $cflags,
            base_flags => $base_flags,
            deps => '',
        });
    }
    $make_frag .= join("", @obj_rules) . $/;

    $make_frag .= main::_render_tt('all_common_lib_dep', { COMMON_LIB => $common_lib });
    $make_frag .= $/;

    $make_frag .= main::_render_tt('common_lib_link_rule', {
        COMMON_LIB => $common_lib,
        COMMON_O_STRING => $common_o_string,
        is_linux => $main::is_linux,
        is_win32 => $main::is_win32,
        common_lib_link_flags => $main::common_lib_link_flags,
        embed_ldflags => $embed_ldflags,
    });
    $make_frag .= $/;

    # Rule for upb-perl-test.o
    $make_frag .= main::_render_tt('upb_perl_test_o', {
        deps => '',
    });
    $make_frag .= $/;

    # Custom C test rules
    my $archlibexp = $Config{archlibexp};

    my $config_file = File::Spec->catfile('t', 'c', 'c_test_config.json');
    my $json_text = Path::Tiny::path($config_file)->slurp_utf8;

    # Replace hardcoded monorepo paths with dynamic path macros
    # In Google3, the dependencies have an extra 'upb/' level
    my $upb_dep_dir = File::Spec->catdir($upb_dir, "upb");

    $json_text =~ s{\.\./upb/}{\$upb_dep_dir/}g;
    $json_text =~ s{\.\./src/}{\$src_dir/}g;
    $json_text =~ s{\.\./third_party/}{\$third_party_dir/}g;

    # Actually, it's better to just replace them with the actual paths
    # because we are about to decode the JSON.
    # We convert backslashes to forward slashes to avoid JSON escaping issues on Windows.
    my $upb_dep_dir_esc = $upb_dep_dir; $upb_dep_dir_esc =~ s{\\}{/}g;
    my $src_dir_esc = $src_dir; $src_dir_esc =~ s{\\}{/}g;
    my $third_party_dir_esc = $third_party_dir; $third_party_dir_esc =~ s{\\}{/}g;

    $json_text =~ s{\$upb_dep_dir}{$upb_dep_dir_esc}g;
    $json_text =~ s{\$src_dir}{$src_dir_esc}g;
    $json_text =~ s{\$third_party_dir}{$third_party_dir_esc}g;

    my $c_test_config = decode_json($json_text);


    my @c_test_targets;
    my $c_test_rules = "# c test rules$/";
    my $test_inc = '$(INC)'; # Inherit INC from WriteMakefile

    foreach my $test_key ( sort keys %$c_test_config ){
        next if $test_key =~ /eval_croak_test/;
        next if $main::is_win32 && $test_key =~ /asan_leak_test/;
        if ($test_key =~ /coro/) {
            if ($Config{archname} !~ /x86_64|i[3456]86/) {
                warn "Skipping coroutine test $test_key on non-x86 architecture ($Config{archname})$/";
                next;
            }
            if (!-f 'vendor/libcoro/coro.h') {
                warn "Skipping coroutine test $test_key because vendor/libcoro/coro.h is missing (JIT fetch failed or skipped)$/";
                next;
            }
        }

        my $target = "t/c/$test_key";
        my $source = "$target.c";
        my $object = "$target.o";
        $target .= ".exe" if $main::is_win32;
        push @c_test_targets, $target;

        my $config = $c_test_config->{$test_key} || {};
        my @extra_src_list;
        my $extra_src_val = $config->{extra_src};
        if (defined $extra_src_val) {
            push @extra_src_list, ref $extra_src_val eq 'ARRAY' ? @{$extra_src_val} : $extra_src_val;
        }
        my $deps = join(' ', @{$config->{deps} || []});
        my $ccflags = $config->{ccflags} || '';
        my $ldflags = $config->{ldflags} || '';
        my $extra_ccflags = $config->{extra_ccflags} || '';

        my @all_objects = ($object);
        my @all_sources = ($source);
        push @all_sources, @extra_src_list;

        foreach my $src_file (@extra_src_list) {
            my $obj_file = $src_file;
            $obj_file =~ s/\.c$/.o/;
            push @all_objects, $obj_file;
        }
        my $all_objects_str = join(" ", @all_objects);

        # Filter all_sources to avoid duplicates with COMMON_C_FILES
        my @test_sources;
        foreach my $s (@all_sources) {
            my $is_common = 0;
            foreach my $common_c (@COMMON_C_FILES) {
                if ($s eq $common_c) {
                    $is_common = 1;
                    last;
                }
            }
            push @test_sources, $s unless $is_common;
        }

        # Rule to compile all .c/.cc to .o for this test
        foreach my $s (@test_sources) {
            my $o = $s;
            $o =~ s/\.cc?$/.o/;
            next if $done_o{$o}++;
            my $compiler = ($s =~ /\.cc$/) ? '$(CXX)' : '$(CC)';
            $c_test_rules .= main::_render_tt('c_test_one_compile', {
                s => $s,
                o => $o,
                deps => $deps,
                dev_deps => '',
                compiler => $compiler,
                embed_cflags => $embed_cflags,
                test_inc => $test_inc,
                extra_ccflags => $extra_ccflags,
                space => ' ',
            });
        }

        # Rule to link the object files into an executable
        my $test_deps = "$all_objects_str \$(COMMON_LIB) t/c/upb-perl-test.o";
        if ($target eq 't/c/convert/sv_to_upb' || $target eq 't/c/convert/upb_to_sv' || $target eq 't/c/integration/050_convert') {
            $test_deps .= " t/data/test_descriptor.bin";
        }

        my $pcre_lib = $main::is_win32 ? '' : '-lpcre2-8';
        my $link_line = join " ", grep { length $_ > 0 } (
            '$(CC)', '$(CCFLAGS)', $extra_ccflags, '-o', $target, $all_objects_str,
            't/c/upb-perl-test.o', '-L$(CURDIR)', '-lprotobufperl',
            $embed_cflags, $embed_ldflags, $ldflags, "$pcre_lib $sanitizer_flags"
        );

        $c_test_rules .= main::_render_tt('c_test_one_link', {
            target => $target,
            test_deps => $test_deps,
            link_line => $link_line,
        });
    }
    $c_test_rules .= "# end c test rules$/";
    $make_frag .= $c_test_rules;

    # C Benchmarks rules
    my @bench_sources = glob("t/c/benchmark/*.c");
    my @c_bench_targets;
    my @benchmark_params = map {
        my $target = $_;
        $target =~ s/\.c$//;
        my $exe_target = $target . ($main::is_win32 ? ".exe" : "");
        push @c_bench_targets, $exe_target;
        { source => $_, target => $exe_target, object => "$target.o" }
    } @bench_sources;

    $make_frag .= main::_render_tt('c_benchmark_rules', {
        benchmarks => \@benchmark_params,
        embed_cflags => $embed_cflags,
        embed_ldflags => $embed_ldflags,
        sanitizer_flags => $sanitizer_flags,
    });

    # Add all C test and benchmark targets to .PHONY
    $make_frag .= main::_render_tt('phony', {
        c_test_targets => \@c_test_targets,
        c_bench_targets => \@c_bench_targets,
    });

    # Rule to generate test_descriptor.bin
    $make_frag .= main::_render_tt('test_descriptor_bin', {
        project_root => $project_root,
    });

    # Target to build all C tests & benchmarks
    $make_frag .= main::_render_tt('build_aggregator_targets', {
        c_test_targets  => \@c_test_targets,
        c_bench_targets => \@c_bench_targets,
    });
    $make_frag .= $/;

    # Rules to run all C tests and benchmarks
    $make_frag .= main::_render_tt('run_targets', {
        c_test_targets  => \@c_test_targets,
        c_bench_targets => \@c_bench_targets,
        archlibexp      => $Config{archlibexp},
        COMMON_LIB => $common_lib,
    });
    $make_frag .= $/;

    # Rule for TSAN test
    $make_frag .= main::_render_tt('tsan_test', {});
    $make_frag .= $/;

    # Rule for protoc-gen-perl-pb executable
    my @plugin_srcs = (
        "protoc/plugin_main.cc",
        "protoc/generator.cc",
        "protoc/helpers.cc",
    );
    my @plugin_objs = map { my $obj = $_; $obj =~ s/\.cc$/\.o/; $obj } @plugin_srcs;
    my $protoc_plugin_exe = $is_win32 ? "bin/protoc-gen-perl-pb.exe" : "bin/protoc-gen-perl-pb";
    my $plugin_upb_c = ($is_google3_dev && !$using_vendor)
        ? File::Spec->catfile($upb_generator_dir, "stage0", "third_party", "protobuf", "compiler", "plugin.upb.c")
        : File::Spec->catfile($upb_generator_dir, "cmake", "google", "protobuf", "compiler", "plugin.upb_minitable.c");
    my $plugin_upb_o = "protoc/plugin.upb.o";
    my $descriptor_upb_c;
    if ($is_google3_dev && !$using_vendor) {
        $descriptor_upb_c = File::Spec->catfile($upb_dir, "net", "proto2", "proto", "descriptor.upb.c");
    } elsif ($using_vendor) {
        $descriptor_upb_c = File::Spec->catfile($upb_dir, "upb", "reflection", "stage0", "google", "protobuf", "descriptor.upb.c");
    } else {
        $descriptor_upb_c = File::Spec->catfile($upb_dir, "reflection", "stage0", "google", "protobuf", "descriptor.upb.c");
    }
    my $descriptor_upb_o = "protoc/descriptor.upb.o";

    my $protoc_cflags = "-g -fPIC -D_GNU_SOURCE -std=c++20 -Wall -DPROTOBUF_PERL_VERSION=\\\"$VERSION\\\" $sanitizer_flags";
    my $g3_inc = $is_google3_dev ? "-I../../.." : "";
    my $protoc_gen_inc = ($is_google3_dev && !$using_vendor)
        ? File::Spec->catdir($upb_generator_dir, 'stage0')
        : File::Spec->catdir($upb_generator_dir, 'cmake');
    my $protoc_inc = $use_system_upb
        ? "-I. -I./protoc -I$project_root -I$src_dir $system_upb_cflags -I" . $cmake_gen_include . " -I" . $protoc_gen_inc . " -I$Config{archlibexp}/CORE $g3_inc $main::mac_inc"
        : "-I. -I./protoc -I$project_root -I$upb_dir -I$src_dir -I$third_party_dir -I" . File::Spec->catdir($third_party_dir, 'utf8_range') . " -I" . $cmake_gen_include . " -I" . $protoc_gen_inc . " -I$Config{archlibexp}/CORE $g3_inc $main::mac_inc";

    foreach my $i (0 .. $#plugin_srcs) {
        $make_frag .= main::_render_tt('protoc_plugin_compile', {
            src => $plugin_srcs[$i],
            obj => $plugin_objs[$i],
            cflags => $protoc_cflags,
            inc => $protoc_inc,
        });
        $make_frag .= $/;
    }

    # Rules for upb plugin objects
    $make_frag .= "$plugin_upb_o: $plugin_upb_c\n\t\$(CC) -fPIC -I. -I$project_root -I$upb_dir -I" . $protoc_gen_inc . " -I" . $cmake_gen_include . " -O2 -c $plugin_upb_c -o $plugin_upb_o\n\n";

    my $absl_libs = $use_system_upb ? $system_upb_libs : "";
    $make_frag .= main::_render_tt('protoc_plugin_link', {
        exe => $protoc_plugin_exe,
        obj => join(" ", @plugin_objs) . " $plugin_upb_o",
        common_lib => $COMMON_LIB,
        common_o => $PURE_UPB_O_STRING,
        absl_libs => $absl_libs,
        sanitizer_flags => $sanitizer_flags,
    });
    $make_frag .= $/;

    # Rules to build the protoc plugin using Bazel
    $make_frag .= main::_render_tt('bazel_protoc_plugin', {});
    $make_frag .= $/;

    # Copy libprotobufperl to blib so it can be found via Rpath without LD_LIBRARY_PATH
    $make_frag .= main::_render_tt('blib_libprotobufperl_copy', {
        ext               => $main::extlib_ext,
        protoc_plugin_exe => $protoc_plugin_exe,
    });

    if ($main::is_win32) {
        $make_frag .= "\nconfig ::\n\t\$(NOECHO) \$(MKPATH) \$(INST_AUTODIR) \$(INST_LIBDIR)\n";
    }
    return $make_frag;

    }

    # Add bazel_build_protoc_plugin to the default dependencies
    sub MY::all_before {
    return '';
    }

my @clean_targets = (
    'blib',
    'third_party',
    "libprotobufperl.$extlib_ext",
    'ppport.h',
    'protoc/plugin_main.o',
    'protoc/generator.o',
    'protoc/helpers.o',
    'protoc/plugin.upb.o',
    'protoc/descriptor.upb.o',
    'protoc-gen-perl-pb',
    @COMMON_O_FILES,
    't/c/upb-perl-test.o',
);
push @clean_targets, 'vendor' if $is_google3_dev;
my %clean_files_map = map { $_ => 1 } @clean_targets;

# Add C test binaries and their objects
if (-f 't/c/c_test_config.json') {
    require JSON::PP;
    require Path::Tiny;
    my $c_test_config = JSON::PP::decode_json(Path::Tiny::path('t/c/c_test_config.json')->slurp_utf8);
    foreach my $test_key (keys %$c_test_config) {
        $clean_files_map{"t/c/$test_key"} = 1;
        $clean_files_map{"t/c/$test_key.o"} = 1;
        my $config = $c_test_config->{$test_key} || {};
        if (my $extra_src = $config->{extra_src}) {
            my @extras = ref $extra_src eq 'ARRAY' ? @$extra_src : ($extra_src);
            foreach my $src (@extras) {
                my $obj = $src;
                $obj =~ s/\.cc?$/.o/;
                $clean_files_map{$obj} = 1;
            }
        }
    }
}
# Add benchmark binaries
foreach my $t (glob("t/c/benchmark/*.c")) {
    $t =~ s/\.c$//;
    $clean_files_map{$t} = 1;
    $clean_files_map{"$t.o"} = 1;
}

our $common_lib_link_flags = '';
our $extra_ldflags = '';
our $mac_inc = '';
our $mac_libs = '';
if ($is_linux) {
    $common_lib_link_flags = '-Wl,-z,origin -Wl,-soname,libprotobufperl.so -Wl,--version-script=libprotobufperl.map'
        . ($use_system_upb && length($system_upb_libs) ? " $system_upb_libs" : '');
    $extra_ldflags = ' -Wl,-z,origin -Wl,-rpath,\$$ORIGIN:\$$ORIGIN/../../..';
} elsif ($is_darwin) {
    $common_lib_link_flags = "-Wl,-install_name,\@rpath/libprotobufperl.$extlib_ext -Wl,-undefined,dynamic_lookup";
    $extra_ldflags = ' -Wl,-rpath,@loader_path';
    if (-d '/opt/homebrew/include') {
        $mac_inc .= ' -I/opt/homebrew/include';
        $mac_libs = ' -L/opt/homebrew/lib';
    }
    if (! -f "$Config{archlibexp}/CORE/EXTERN.h") {
        my $sdk_path = `xcrun --show-sdk-path 2>/dev/null`;
        chomp $sdk_path if $sdk_path;
        if ($sdk_path && -d "$sdk_path/$Config{archlibexp}/CORE") {
            $mac_inc .= " -I$sdk_path/$Config{archlibexp}/CORE";
        }
    }
}

# Generated plugin binary, test fixtures/classes, and vendored upb object tree
for my $path (qw(
    bin/protoc-gen-perl-pb
    bin/protoc-gen-perl-pb.exe
    t/data
    t/generated
    upb
)) {
    $clean_files_map{$path} = 1;
}

my @clean_files = sort keys %clean_files_map;

if (!-f 'Protobuf.xs' && -f 'maint/generate_xs.pl') {
    print "Protobuf.xs missing, generating...\n";
    system($perl, 'maint/generate_xs.pl') == 0 or die "Failed to generate Protobuf.xs: $!";
}

sub MY::fixin {
    my $self = shift;
    return '' if $is_win32;
    return $self->SUPER::fixin(@_);
}

WriteMakefile(
    NAME              => 'Protobuf',
    VERSION           => $VERSION,
    MIN_PERL_VERSION  => '5.012',
    EXE_FILES         => ($is_win32 ? ['bin/protoc-gen-perl-pb.exe'] : ['bin/protoc-gen-perl-pb']),
    MAN1PODS          => {},
    ABSTRACT          => 'High-performance Protocol Buffers implementation using upb',
    PREREQ_PM         => {
      'Moo'             => 0,
      'Type::Tiny'      => 0,
      'Types::Standard' => 0,
      'Log::Any'        => 0,
      'JSON::PP'        => 0,
      'Math::BigInt'    => 0,
      'MIME::Base64'    => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        prereqs     => {
            runtime => {
                recommends => {
                    'Cpanel::JSON::XS' => 0,
                },
                suggests => {
                    'PDL::IO::Protobuf' => 0,
                },
            },
        },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl.git',
                web  => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl',
            },
            bugtracker => {
                web  => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues',
            },
        },
        no_index => {
            directory => [ 'xlib', 't', 'inc', 'local', 'lib/Google', 'lib/Conformance', 'lib/Protobuf_test_messages' ],
            package   => [
                'Google::ProtocolBuffers::Dynamic',
                'Google::Protobuf',
                'Google::Protobuf::Any',
                'Google::Protobuf::Duration',
                'Google::Protobuf::Timestamp',
                'Google::Protobuf::FieldMask',
                'Google::Protobuf::Struct',
                'Google::Protobuf::Wrappers',
                'Google::Protobuf::Empty',
                'Conformance',
            ],
        },
    },
    TEST_REQUIRES => {
      'Test::More'       => 0,
      'File::Spec'       => 0,
      'Path::Tiny'       => 0,
      'Capture::Tiny'    => 0,
    },
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => 0,
        'Config'              => 0,
        'File::Spec'          => 0,
        'File::Find'          => 0,
        'ExtUtils::Embed'     => 0,
        'Template'            => 0,
        'Path::Tiny'          => 0,
        'Cwd'                 => 0,
        'Devel::PPPort'       => 0,
    },
    AUTHOR            => 'C.J. Collier <cjac@colliertech.org>',
    LICENSE           => 'perl_5',
    DEFINE            => ($is_google3_dev ? '-DGOOGLE3' : ''),
    INC               => do {
        my $inc = $use_system_upb
            ? "-I. -I$project_root -I$src_dir -I$libcoro_dir $system_upb_cflags -I\$(PERL_INC)$mac_inc"
            : "-I. -I$project_root -I$upb_dir -I$src_dir -I$third_party_dir -I$libcoro_dir -I" . File::Spec->catdir($third_party_dir, 'utf8_range') . " -I$cmake_gen_include -I\$(PERL_INC)$mac_inc";
        $inc =~ s{\\}{/}g if $is_win32;
        $inc;
    },
    MYEXTLIB          => "libprotobufperl.$extlib_ext",
    CCFLAGS           => "-g $Config{ccflags} -fPIC $sanitizer_flags",
    LIBS              => ['-L$(CURDIR) -lprotobufperl' . ($use_system_upb && length($system_upb_libs) ? " $system_upb_libs" : '') . $mac_libs],
    LDDLFLAGS         => "$Config{lddlflags} $sanitizer_flags$extra_ldflags$mac_libs" . ($ENV{LDFLAGS} ? " $ENV{LDFLAGS}" : ''),
    LDFLAGS           => "$Config{ldflags} $sanitizer_flags$extra_ldflags$mac_libs" . ($ENV{LDFLAGS} ? " $ENV{LDFLAGS}" : ''),
    MAN1PODS          => {
        'pod/protoc-gen-perl-pb.pod' => '$(INST_MAN1DIR)/protoc-gen-perl-pb.$(MAN1EXT)',
    },

    # Clean the generated object files and the static library
    clean             => { FILES => join(' ', sort @clean_files) },
    realclean         => { FILES => 'Protobuf-*.tar.gz lua ruby perl local MANIFEST.bak make.log test_c.log Protobuf.xs BUILD.bazel META.json META.yml' },

    dist              => {
        PREOP => '$(PERL) -MExtUtils::Manifest=mkmanifest -e "mkmanifest"',
    },
);

package MY;

# Modify the MY::test subroutine

sub test {
    my $self = shift;
    return main::_render_tt('my_test', {
        is_darwin => $main::is_darwin,
        jobs      => $main::num_cores,
    });
}

sub dist_basics {
    my $self = shift;
    my $inherited = $self->SUPER::dist_basics(@_);
    my $check_code = "\t\$(PERL) -Ilib maint/release_lint.pl\n";
    $inherited =~ s/(distcheck\s*:)/$1 release_lint\n\nrelease_lint :\n$check_code\n/;
    return $inherited;
}

package main;
1;

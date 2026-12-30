package Perl::Standalone::Native v0.2.0;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

our $TRIAL = 0;

use Config;
use Compress::Raw::Zlib qw(Z_STREAM_END);
use DynaLoader ();
use MIME::Base64 qw(decode_base64);
use POSIX ();

# bridge.c declares Perl API functions without including Perl headers.
# A calling convention mismatch can crash Perl before eval can recover.
sub target () {
    my $error = "Unsupported native Perl ABI";

    # DynaLoader needs dynamic loading support to map the bridge and the
    # user library, resolve their symbols and install the bridge XSUB.
    die "$error: usedl is disabled" unless $Config{usedl};

    # Only Linux has 32-bit bridges. A Perl built with -Duse64bitint
    # can have 64-bit UVs even when pointers occupy four bytes.
    my $ptrsize = $Config{ptrsize};
    die "$error: unsupported ptrsize $ptrsize"
        unless $ptrsize == 8 || ($^O eq 'linux' && $ptrsize == 4);
    die "$error: unsupported uvsize $Config{uvsize}"
        unless $Config{uvsize} == 8 || ($ptrsize == 4 && $Config{uvsize} == 4);

    # The XSUB reuses its incoming stack mark and arguments for _collect.
    # We have not verified that handoff on a reference-counted argument
    # stack. Skip builds that explicitly enable it in the compiler flags.
    die "$error: -DPERL_RC_STACK is enabled" if $Config{ccflags} =~ /-DPERL_RC_STACK\b/;

    # The bridge declares Perl's STRLEN as size_t for sv_2pv_flags and
    # sv_setpvn. All supported targets have pointer-sized lengths.
    die "$error: sizesize != ptrsize" unless $Config{sizesize} == $ptrsize;

    # Perl uses I32 for the flags of call_pv and get_sv, and for the
    # return value of call_pv before Perl 5.40.
    die "$error: i32size != 4" unless $Config{i32size} == 4;

    # The bridge uses C int for I32 and unsigned int for the U32 flags
    # of sv_2pv_flags. Both must be 32-bit.
    die "$error: intsize != 4" unless $Config{intsize} == 4;

    # All bundled images are little-endian. The bridge copies the packed
    # address directly into a function pointer without swapping bytes.
    my $order = $Config{uvsize} == 8 ? '12345678' : '1234';
    die "$error: byteorder != $order" unless $Config{byteorder} eq $order;

    # Native code can bypass taint checks and the bridge does not
    # propagate input taint to its result. Exclude both -T and -t.
    die "$error: taint mode is enabled" if ${^TAINT};

    # Use the interpreter architecture even when an x64 Perl runs under
    # emulation. The Windows bridge expects a DLL-backed Strawberry Perl.
    if ($^O eq 'MSWin32') {
        die "$error: expected MSWin32-x64-multi-thread, got $Config{archname}"
            unless $Config{archname} =~ /\AMSWin32-x64-multi-thread\b/;
        die "$error: usemultiplicity is disabled" unless $Config{usemultiplicity};
        return 'windows_amd64';
    }

    # A 32-bit Perl can run on a 64-bit kernel. Do not use uname to
    # select its bridge or assume that every ARM Perl uses hard float.
    if ($ptrsize == 4) {
        return 'linux_i686' if $Config{archname} =~ /\Ai686-linux\b/;
        return 'linux_arm' if $Config{archname} =~ /\Aarm(?:v[78]l)?-linux-(?:gnu|musl)eabihf\b/;
        die "Unsupported native CPU: $Config{archname}";
    }

    # Only these OS and CPU pairs have bundled bridge images. Normalize
    # uname's architecture names to the bridge module names.
    die "Unsupported native platform: $^O" unless $^O eq 'linux' || $^O eq 'darwin' || $^O eq 'freebsd';
    my $machine = (POSIX::uname())[4] // 'unknown';
    my $arch = $machine =~ /\A(?:x86_64|amd64)\z/ ? 'amd64'
             : $machine =~ /\A(?:arm64|aarch64)\z/ ? 'arm64' : die "Unsupported native CPU: $machine";
    return $^O . "_$arch";
}

my sub write_image ($fh, $bytes) {
    binmode $fh, ':raw' or die "Cannot set native image mode: $!";
    my $offset = 0;
    while ($offset < length $bytes) {
        my $n = syswrite($fh, $bytes, length($bytes) - $offset, $offset);
        die "Cannot write native image: $!" unless $n;
        $offset += $n;
    }
}

my sub loader_error () {
    my $error = DynaLoader::dl_error() // 'unknown loader error';
    $error =~ s/\0+\z//;
    return $error;
}

my sub load_memfd ($bytes) {
    require Perl::Standalone::Native::Memfd;
    my $fh = Perl::Standalone::Native::Memfd::create() or return;
    write_image($fh, $bytes);
    return unless Perl::Standalone::Native::Memfd::seal($fh);
    my $path = '/proc/self/fd/' . fileno $fh;
    my $lib = DynaLoader::dl_load_file($path, 0) or return;
    return { lib => $lib, path => $path, fh => $fh };
}

my sub load_tempfile ($bytes) {
    if ($^O eq 'MSWin32') {
        require Perl::Standalone::Native::Windows;
        return Perl::Standalone::Native::Windows::load($bytes, \&write_image);
    }
    require File::Temp;
    # A writable parent without the sticky bit would let another user
    # replace the name before dlopen. Ignore environment overrides.
    my @stat = stat '/tmp';
    die "Unsafe native temporary directory" unless @stat && -d _ && $stat[4] == 0
        && (!($stat[2] & 0022) || ($stat[2] & 01000));
    my $fh = File::Temp->new(DIR => '/tmp', UNLINK => 1);
    write_image($fh, $bytes);
    my $path = $fh->filename;
    my $lib = DynaLoader::dl_load_file($path, 0) or die "Load native image: " . loader_error();
    # File::Temp removes the file when the handle leaves scope, also on errors.
    return { lib => $lib, path => $path };
}

our ($binding, $input, $input2, $output);
sub _collect {
    ($input, $input2) = @_;
    die "Native bridge requires bytes"
        if !defined($input) || ref($input) || utf8::is_utf8($input)
        || (@_ == 2 && (!defined($input2) || ref($input2) || utf8::is_utf8($input2)));
}

my sub module_image ($prefix, $target) {
    die "Invalid Perl module name" unless defined($prefix) && !ref($prefix)
        && $prefix =~ /\A[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)*\z/;
    my $module = "$prefix\::$target";
    (my $file = "$module.pm") =~ s{::}{/}g;
    require $file;
    my $image = $module->can('image') or die "Missing image() in $module";
    return scalar $image->();
}

# DynaLoader keeps the mapping until explicitly unloaded. Retain the
# descriptor even after failed symbol lookup because dlopen may remember
# /proc/self/fd/N after that number is recycled.
my @memfds;
my sub map_image ($image, $target, $mode) {
    die "Invalid native image" unless ref($image) eq 'HASH'
        && defined($image->{target}) && !ref($image->{target});
    die "Expected native image for $target, got $image->{target}" unless $image->{target} eq $target;
    my $data = $image->{data};
    die "Invalid native image data" unless defined($data) && !ref($data) && length($data);
    my $compressed = decode_base64($data);
    my $stream = Compress::Raw::Zlib::Inflate->new or die "Cannot initialize native image decompressor";
    my $bytes = '';
    die "Corrupt native image" unless $stream->inflate($compressed, $bytes) == Z_STREAM_END
        && !length($compressed) && length($bytes);

    my $handle;
    if ($mode eq 'auto' && $^O eq 'linux') {
        local $@;
        $handle = eval { load_memfd($bytes) };
    }
    $handle //= load_tempfile($bytes);
    push @memfds, $handle->{fh} if $handle->{fh};
    return $handle;
}

my sub find_symbol ($handle, $name) {
    return DynaLoader::dl_find_symbol($handle->{lib}, $name)
        || die "Missing $name: " . loader_error();
}

my sub install_bridge ($target, $mode) {
    my $image = module_image('Perl::Standalone::Native::Bridge', $target);
    my $handle = map_image($image, $target, $mode);
    my $symbol = 'bridge_v2_' . ($Config{usemultiplicity} ? 'multi' : 'single');
    $symbol .= '_wide' if $^V ge v5.40.0;
    my $addr = find_symbol($handle, $symbol);
    return DynaLoader::dl_install_xsub(__PACKAGE__ . '::_invoke', $addr, $handle->{path})
        || die "Cannot register $symbol";
}

my sub check_target ($mode) {
    die "Unknown native loader" unless $mode eq 'auto' || $mode eq 'file';
    return target();
}

my sub library ($class, $handle, $target, $mode) {
    state $invoke;
    $invoke //= install_bridge($target, $mode);
    return bless { handle => $handle, invoke => $invoke }, $class;
}

sub load ($class, $prefix, $mode = 'auto') {
    my $target = check_target($mode);
    my $image = module_image($prefix, $target);
    return library($class, map_image($image, $target, $mode), $target, $mode);
}

sub load_image ($class, $image, $mode = 'auto') {
    my $target = check_target($mode);
    return library($class, map_image($image, $target, $mode), $target, $mode);
}

sub load_file ($class, $source, $mode = 'auto') {
    my $target = check_target($mode);
    require Cwd;
    die "Expected a library path" if !defined($source) || ref($source) || $source =~ /\0/;
    my $path = Cwd::abs_path($source);
    die "No native library at $source" unless defined($path) && -f $path;
    my $lib = DynaLoader::dl_load_file($path, 0) or die "Load $path: " . loader_error();
    return library($class, { lib => $lib, path => $path }, $target, $mode);
}

my sub bind_function ($self, $name, $inputs) {
    die "Native DLL unavailable during teardown" if $^O eq 'MSWin32' && ${^GLOBAL_PHASE} eq 'DESTRUCT';
    die "Invalid native function" unless defined($name) && !ref($name)
        && $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    # J follows UV width. L always packs four bytes in native order.
    my $binding_bytes = pack($Config{ptrsize} == 4 ? 'LC' : 'JC', find_symbol($self->{handle}, $name), $inputs);
    my $invoke = $self->{invoke};
    my $expected = $inputs == 1 ? "one argument" : "two arguments";
    return sub {
        die "Expected $expected for $name" unless @_ == $inputs;
        # DLL references may already have been released by global destruction.
        die "Native DLL unavailable during teardown" if $^O eq 'MSWin32' && ${^GLOBAL_PHASE} eq 'DESTRUCT';
        local $binding = $binding_bytes;
        local ($input, $input2, $output);
        $invoke->(@_);
        return $output;
    };
}

sub function ($self, $name) { bind_function($self, $name, 1) }
sub function2 ($self, $name) { bind_function($self, $name, 2) }

1;
__END__

=encoding utf-8

=head1 NAME

Perl::Standalone::Native - Call native byte transformations using a bundled bridge

=head1 SYNOPSIS

Build a module for the current host with the installed command.

  perl-standalone-native --module My::App::Images reverse.c

Call the function from Perl with C<lib> in C<@INC>.

  use v5.24;
  use Perl::Standalone::Native;

  my $lib = Perl::Standalone::Native->load('My::App::Images');
  my $reverse = $lib->function('reverse');
  say $reverse->('hello');  # olleh

Alternatively, load a shared library directly.

  my $lib = Perl::Standalone::Native->load_file('./reverse.so');

=head1 DESCRIPTION

Perl::Standalone::Native calls C functions that transform one or two byte
strings into a byte string. The C code needs no Perl headers. The module includes a
prebuilt bridge for each supported platform. Use L<perl-standalone-native>
to package one or more compiled libraries as Perl data. Recipients
need Perl 5.24 or later, this module, core modules and any external
libraries required by the application.

B<Experimental.> Only use trusted libraries and functions whose
exact signature you know. Loading an image can execute arbitrary
native code. A wrong signature or an incompatible ABI can crash Perl.

=head1 METHODS

=head2 load

  my $lib = Perl::Standalone::Native->load('My::App::Images');

The loader appends the current target and requires only that module,
for example C<My::App::Images::linux_amd64>. Use a trusted C<@INC>.
When bundling a script, include the application and
C<Perl::Standalone::Native::Bridge> modules for each desired target.
No parent image module is needed.

=head2 load_image

  use My::App::Images::linux_amd64;
  my $image = My::App::Images::linux_amd64::image();
  my $lib = Perl::Standalone::Native->load_image($image);

C<image()> returns a hash reference with C<target> and C<data>.
The target must match C<Perl::Standalone::Native::target()>.
The data is a zlib-compressed library encoded in Base64. Verify the
provenance and contents of the library before packaging it.

=head2 load_file

  my $lib = Perl::Standalone::Native->load_file('./reverse.so');

Relative paths are resolved from the working directory.

=head2 Loading and lifetime

All three methods accept an optional second argument, C<auto> or C<file>.
On Linux amd64 and arm64, the default C<auto> loader tries a memfd for
embedded images, including the bridge, and falls back to a temporary file.
FreeBSD, macOS and 32-bit Linux use temporary files under C</tmp>, which
must allow executable mappings. Use C<file>
to skip the memfd attempt. The bridge is installed once, using the
mode of the first successful load.

Load each library once and keep the returned object or function references.
Each load asks the system loader to map the library again. Mappings stay
alive for the interpreter's lifetime, even after the object goes out of
scope. Each call to C<function> or C<function2> resolves the symbol again.
Loading and symbol lookup raise exceptions on failure.

On Windows, embedded DLLs stay in temporary directories while mapped.
Use a trusted private temporary directory. The loader attempts cleanup
during normal interpreter teardown. Abrupt termination can leave files
behind.

=head2 function

  my $call = $lib->function('reverse');
  my $result = $call->($bytes);

Use C<function> for a C function with one input.

  size_t reverse(const unsigned char *in, size_t len,
                 unsigned char *out, size_t capacity);

Read at most C<len> bytes and write at most C<capacity> bytes (currently
16,401). The buffers are valid only during the call. Return the number
of output bytes, or C<SIZE_MAX> on failure. The module cannot check a
function's type or prevent buffer overruns.

The code reference takes one byte string without the UTF-8 flag and
returns bytes, including an empty string. A returned size greater than
the capacity yields C<undef>. Invalid arguments raise an exception.

=head2 function2

  my $search = $lib->function2('search');
  my $result = $search->($index, $query);

Use C<function2> to pass two byte strings separately, for example to
search a large index without concatenating it with each query.

  size_t search(const unsigned char *index, size_t index_len,
                const unsigned char *query, size_t query_len,
                unsigned char *out, size_t capacity);

Both arguments must be byte strings without the UTF-8 flag. The same
buffer lifetime, output limit and return rules apply as for L</function>.
The bridge does not clear its output buffer after either kind of call.

=head1 PLATFORMS

The bundled images support FreeBSD, Linux and macOS on amd64 and arm64,
32-bit Linux on i686 and ARMv7 hard-float (armhf), and 64-bit Strawberry
Perl on Windows amd64. On 32-bit Linux the loader checks C<Config>
for an i686 or hard-float ARM Perl. The loader checks dynamic
loading support, byte order and integer and pointer widths. Taint mode
and builds advertising C<-DPERL_RC_STACK> are unsupported. The Windows
bridge expects a Perl executable that imports C<RunPerl> from a Perl
DLL. Do not call it during global destruction.

The same bridge is shared by multiple Perl releases. Compatibility
checks cannot guarantee that a new Perl ABI will work.

=head1 SEE ALSO

L<perl-standalone-native> compiles a C source file for the current host or
packages prebuilt libraries for several platforms in separate Perl modules.

For C functions with other signatures, these foreign function interfaces
let you declare the argument and return types in Perl.

=over 4

=item *

L<FFI::Platypus> uses C<libffi> to call native functions. Its C<attach>
method exposes a C function as a named Perl subroutine.

=item *

L<Affix> uses C<infix> to generate code for the call at runtime.
C<wrap> returns a code reference and C<affix> installs a named Perl
subroutine.

=back

Like Perl::Standalone::Native, L<P5NCI> returns a closure that passes the C
function's address to a wrapper. Its C<load_func> selects a wrapper by
signature from a set built at installation time. Perl::Standalone::Native
ships a prebuilt bridge for L<one input|/function> or L<two inputs|/function2>.

=head1 ARTIFACT ATTESTATIONS

GitHub Artifact Attestations are generated for release tarballs uploaded to
CPAN. If you care about provenance for the uploaded tarballs, see:

L<https://github.com/skaji/perl-standalone-native/attestations>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Shoichi Kaji <skaji@cpan.org>

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut

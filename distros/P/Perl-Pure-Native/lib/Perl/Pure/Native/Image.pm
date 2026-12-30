package Perl::Pure::Native::Image;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Compress::Zlib qw(compress);
use Digest::SHA qw(sha256_hex);
use Exporter 'import';
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use MIME::Base64 qw(encode_base64);

our @EXPORT_OK = qw(check_module read_image write_module);

sub check_module ($module) {
    die "Invalid Perl module name '$module'\n"
        unless $module =~ /\A[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)*\z/;
}

# Inspect headers without loading the library. These checks catch packaging
# mistakes. Only use trusted binaries with the expected calling convention.
my sub elf ($bytes, $os, $arch) {
    my %machine = (amd64 => 62, arm64 => 183, i686 => 3, arm => 40);
    my $small = $arch eq 'i686' || $arch eq 'arm';
    my ($class, $header, $entry) = $small ? (1, 52, 32) : (2, 64, 56);
    return unless length($bytes) >= $header
        && substr($bytes, 0, 7) eq "\x7fELF" . chr($class) . "\x01\x01"
        && substr($bytes, 16, 4) eq pack('vv', 3, $machine{$arch});
    # Some linkers use the generic System V ABI for both platforms.
    my $abi = ord substr($bytes, 7, 1);
    return if $abi && $abi != ($os eq 'freebsd' ? 9 : 3);
    if ($arch eq 'arm') {
        # EABI version 5, hard-float calling convention.
        my $flags = unpack 'x36 V', $bytes;
        return unless ($flags & 0xff000600) == 0x05000400;
    }
    my ($offset, $high) = $small ? (unpack('x28 V', $bytes), 0) : unpack('x32 V2', $bytes);
    my ($size, $count) = unpack($small ? 'x42 v2' : 'x54 v2', $bytes);
    return unless !$high && $offset >= $header && $size == $entry && $count
        && $offset + $size * $count <= length($bytes);
    # Position-independent executables also use ET_DYN. Exclude a PT_INTERP.
    for my $i (0 .. $count - 1) {
        return if unpack('V', substr($bytes, $offset + $size * $i, 4)) == 3;
    }
    return 1;
}

my sub macho ($bytes, $arch) {
    my $cpu = $arch eq 'amd64' ? 0x01000007 : 0x0100000c;
    return unless length($bytes) >= 32 && substr($bytes, 0, 8) eq pack('VV', 0xfeedfacf, $cpu);
    my ($type, $count, $size) = unpack 'x12 V3', $bytes;
    return ($type == 6 || $type == 8) && $count && $count * 8 <= $size
        && 32 + $size <= length($bytes);
}

my sub pe ($bytes) {
    return unless length($bytes) >= 64 && substr($bytes, 0, 2) eq 'MZ';
    my $offset = unpack 'x60 V', $bytes;
    return unless $offset >= 64 && $offset + 26 <= length($bytes)
        && substr($bytes, $offset, 4) eq "PE\0\0";
    my ($cpu, $count, $size, $flags, $magic) = unpack 'v2 x12 v3', substr($bytes, $offset + 4, 22);
    # AMD64, executable DLL, PE32+ optional header and a section table.
    return $cpu == 0x8664 && ($flags & 0x2002) == 0x2002 && $magic == 0x20b
        && $size >= 112 && $count && $offset + 24 + $size + 40 * $count <= length($bytes);
}

sub read_image ($target, $path) {
    die "Unknown image target '$target'\n"
        unless $target =~ /\A(?:(?:linux|darwin|freebsd)-(?:amd64|arm64)|linux-(?:i686|arm)|windows-amd64)\z/;
    die "No library at $path\n" unless -f $path;
    open my $fh, '<:raw', $path or die "Open $path: $!\n";
    local $/;
    my $bytes = <$fh> // die "Read $path: $!\n";
    close $fh or die "Close $path: $!\n";
    my ($os, $arch) = split /-/, $target;
    if ($os eq 'linux' || $os eq 'freebsd') {
        die "Expected an ELF shared object for $target in $path\n" unless elf($bytes, $os, $arch);
    } elsif ($os eq 'darwin') {
        die "Expected a Mach-O dylib or bundle for $target in $path\n" unless macho($bytes, $arch);
    } else {
        die "Expected a PE32+ DLL for $target in $path\n" unless pe($bytes);
    }
    return $bytes;
}

sub write_module ($module, $root, $images, $header) {
    check_module($module);
    my @parts = split /::/, $module;
    my $name = pop @parts;
    my $dir = File::Spec->catdir($root, @parts);
    my $path = File::Spec->catfile($dir, "$name.pm");
    make_path($dir);
    # Rename only after the complete file has been written successfully.
    my $fh = File::Temp->new(DIR => $dir);
    binmode $fh, ':raw' or die "Set binary mode for $path: $!\n";
    print {$fh} "package $module;\nuse v5.24;\nuse warnings;\n\n",
        $header, "sub images {\n    return {\n" or die "Write $path: $!\n";
    for my $target (sort keys %$images) {
        my $bytes = $images->{$target};
        my $digest = sha256_hex($bytes);
        my $compressed = compress($bytes, 9) // die "Compress image for $target\n";
        my $data = encode_base64($compressed);
        print {$fh} "        '$target' => ['$digest', <<'IMAGE'\n", $data, "IMAGE\n        ],\n"
            or die "Write $path: $!\n";
    }
    print {$fh} "    };\n}\n\n1;\n" or die "Write $path: $!\n";
    close $fh or die "Close $path: $!\n";
    my $tmp = $fh->filename;
    chmod(0666 & ~umask, $tmp) or die "Set permissions for $path: $!\n" unless $^O eq 'MSWin32';
    rename $tmp, $path or die "Replace $path: $!\n";
    $fh->unlink_on_destroy(0);
    say "Created $path (" . join(', ', sort keys %$images) . ")";
}

1;

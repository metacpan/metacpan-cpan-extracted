use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use Compress::Zlib qw(uncompress);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use File::Temp ();
use MIME::Base64 qw(decode_base64);
use Test::More;
use Perl::Pure::Native::CLI ();

my $dir = File::Temp->newdir;
my $root = "$dir/output dir";
my $path = File::Spec->rel2abs("$root/My/App/Images.pm");

my sub run (@args) {
    open local *STDOUT, '>', \my $output or die $!;
    Perl::Pure::Native::CLI::run(@args);
    return $output;
}

my sub read_module () {
    open my $fh, '<:raw', $path or die "Read $path: $!";
    local $/;
    return <$fh>;
}

my sub write_file ($path, $bytes) {
    open my $fh, '>:raw', $path or die "Create $path: $!";
    print {$fh} $bytes or die "Write $path: $!";
    close $fh or die "Close $path: $!";
}

# Only the headers are needed. No compiler or native code runs in this test.
my sub elf ($cpu, $segment, $abi = 0) {
    return pack 'a16 vv x12 V x18 vv x6 V x52', "\x7fELF\x02\x01\x01" . chr($abi),
        3, $cpu, 64, 56, 1, $segment;
}
my sub elf32 ($cpu, $segment, $flags = 0) {
    return pack 'a16 vv x8 V x4 V x2 vv x6 V x28', "\x7fELF\x01\x01\x01",
        3, $cpu, 52, $flags, 32, 1, $segment;
}
my sub macho ($cpu, $type) {
    return pack 'V10', 0xfeedfacf, $cpu, 0, $type, 1, 8, 0, 0, 1, 8;
}
my sub pe ($cpu, $flags) {
    return pack 'a60 V a4 vv x12 vvv x110 x40', 'MZ', 64, 'PE', $cpu, 1, 112, $flags, 0x20b;
}

my %libraries = (
    'darwin-amd64'  => macho(0x01000007, 8),
    'darwin-arm64'  => macho(0x0100000c, 6),
    'freebsd-amd64' => elf(62, 1, 9),
    'freebsd-arm64' => elf(183, 1, 9),
    'linux-amd64'   => elf(62, 1),
    'linux-i686'    => elf32(3, 1),
    'linux-arm'     => elf32(40, 1, 0x05000400),
    'linux-arm64'   => elf(183, 1),
    'windows-amd64' => pe(0x8664, 0x2022),
);
my @targets = sort keys %libraries;
my @args = ('--module', 'My::App::Images', '--output-dir', $root);
my @files;
for my $target (@targets) {
    my $file = "$dir/lib=$target";
    write_file($file, $libraries{$target});
    push @files, "$target=$file";
}

like run('--help'), qr/--image TARGET=FILE/, 'usage';
run(@args, map { ('--image', $_) } reverse @files);
my $source = read_module();
run(@args, map { ('--image', $_) } @files);
is read_module(), $source, 'reproducible output regardless of input order';
is_deeply [ $source =~ /^        '(.+?)' =>/mg ], \@targets, 'sorted targets';
do $path or die $@ || $!;
my $images = My::App::Images::images();
is_deeply [ sort keys %$images ], \@targets, 'all requested targets';
for my $target (@targets) {
    my ($digest, $data) = $images->{$target}->@*;
    is $digest, sha256_hex($libraries{$target}), "$target digest";
    is uncompress(decode_base64($data)), $libraries{$target}, "$target bytes";
}

for my $case (
    [qr/Usage/, ()],
    [qr/Usage/, 'a.c', 'b.c'],
    [qr/Usage/, '--image', $files[0], 'eg/reverse.c'],
    [qr/Invalid Perl module/, '--module', '../Other', '--image', $files[0]],
    [qr/Invalid Perl module/, '--module', "My::X;\ndie", '--image', $files[0]],
    [qr/Expected --image/, '--image', 'linux-amd64'],
    [qr/Unknown image target/, '--image', 'linux-x86=file'],
    [qr/Duplicate target/, '--image', $files[0], '--image', $files[0]],
    [qr/No library/, '--image', "linux-arm64=$dir/missing"],
) {
    my ($error, @extra) = @$case;
    eval { run(@args, @extra) };
    like $@, $error, 'reject invalid arguments';
}

for my $case (
    ['freebsd-arm64', elf(62, 1, 9)],
    ['freebsd-amd64', elf(62, 1, 3)],
    ['linux-amd64', elf(62, 1, 9)],
    ['linux-i686', elf(3, 1)],
    ['linux-i686', elf32(3, 3)],
    ['linux-i686', substr(elf32(3, 1), 0, -1)],
    ['linux-arm', elf32(40, 1, 0x05000200)],
    ['linux-arm', elf32(3, 1)],
    ['linux-arm64', elf(62, 1)],
    ['linux-amd64', elf(62, 3)],
    ['darwin-amd64', macho(0x0100000c, 6)],
    ['darwin-arm64', macho(0x0100000c, 2)],
    ['windows-amd64', pe(0xaa64, 0x2022)],
    ['windows-amd64', pe(0x8664, 0x0022)],
    ['windows-amd64', "MZ" . ("\xff" x 64)],
) {
    my ($target, $bytes) = @$case;
    write_file("$dir/invalid", $bytes);
    eval { run(@args, '--image', "$target=$dir/invalid") };
    like $@, qr/Expected .* for $target/, "reject invalid $target image";
}
is read_module(), $source, 'invalid input leaves the existing module intact';
run(@args, '--image', $files[0]);
unlike read_module(), qr/linux-amd64/, 'a new invocation replaces the entire target set';

done_testing;

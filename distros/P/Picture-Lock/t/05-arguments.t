#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use File::Spec ();
use File::Temp ();
use overload ();
use Math::BigInt;
use Picture::Lock;
use Picture::Lock::Picker;

# Half of the doors below are given a directory to walk or to fill, in ways
# that are written for the disk of a POSIX system. What a door does with its
# arguments is the same on every system, so on Windows the whole of it is
# left to the others, and t/57-windows.t tries the disk there.
plan skip_all => 'the doors read their arguments the same on every system, and half of these want the disk of a POSIX system' if $^O eq 'MSWin32';

# An argument may be a scalar whose value is fetched when it is read: a tied
# one, a capture variable, an element of a tied array. Every function here is
# called with each of its arguments as such a scalar in turn, and must answer
# as it does for the plain value, after one fetch and no more.
# The scalar is undef before it is tied, so that nothing the function could
# learn from it without fetching is true.

my $tied  = 'Picture::Lock::Fetched';
my $stood = 'Picture::Lock::Stood';
{
    no strict 'refs';
    *{"${tied}::TIESCALAR"} = sub { return bless { value => $_[1], fetched => 0, stored => 0 }, $_[0] };
    *{"${tied}::FETCH"}     = sub { $_[0]{fetched}++; return $_[0]{value} };
    *{"${tied}::STORE"}     = sub { $_[0]{stored}++; $_[0]{value} = $_[1]; return };
}
overload::OVERLOAD($stood, '""' => sub { $_[0]{said}++; return $_[0]{text} }, fallback => 1);

sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return 'object ' . $thing->hexdigest if ref $thing;
    return unpack 'H*', $thing;
}

# What a call gave: its list, flattened, or the message it died with.
sub outcome {
    my $code = shift;
    my @got;
    return 'died: ' . $@ unless eval { @got = $code->(@_); 1 };
    return join ' ', 'gave', map { flat($_) } @got;
}

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $png = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
{
    open my $out, '>:raw', "$dir/a.png" or die "cannot write $dir/a.png: $!";
    print {$out} $png;
    close $out;
}

my $pixel = do {
    open my $in, '<:raw', 't/data/pixels/png-one.png' or die "cannot read t/data/pixels/png-one.png: $!";
    local $/;
    <$in>;
};
my $text   = 'abcd' x 20;
my $block  = Picture::Lock::compress($text);
my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
my ($offsets, $encoded) = Picture::Lock::_clicks_enrol(\@clicks, 1920, 1080, 19);
my $hash   = Picture::Lock::_image_hash($png);
my @limits = (8, 64, 1, 3, 1, 2, 16);
my @grid   = (radius => 13, width => 1920, height => 1080);
my @cost   = (memory => 16, passes => 1, lanes => 1);
my @seed   = (salt => 's' x 16, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32);
my $script = join '', map { chr(($_ * 7 + 3) % 256) } 0 .. 399;
my $text_clicks = '412,96 1310,540 88,901 960,333 1702,77';
my $stored = do {
    Picture::Lock::_random_script($script);
    my $made = Picture::Lock::generate_password(image_bytes => $png, clicks => $text_clicks, radius => 13, memory => 1024, passes => 1, lanes => 1);
    Picture::Lock::_random_fails(0);
    $made;
};
my $header = Picture::Lock::_header_build(image_hash => $hash, clicks => \@clicks, passphrase => 'a passphrase',
    @grid, @cost, limits => \@limits, @seed);

# A small tree on the disk, the same tree as a stream, and an empty directory
# for every call that fills one.
my @tree = ([ 'D', '', 0755, 1000, 0, 0, '' ], [ 'F', 'kept', 0644, 1000, 0, 4, 'kept' ], [ 'L', 'link', 0, 1000, 0, 0, 'kept' ]);
my $stream = (Picture::Lock::_tree_encode(@tree))[1];
mkdir "$dir/$_" or die "cannot make $dir/$_: $!" for 'tree', 'filled';
for my $name ('kept', 'out.piclock') {
    open my $out, '>:raw', "$dir/tree/$name" or die "cannot write $dir/tree/$name: $!";
    print {$out} $name;
    close $out;
}
# A stream sealed under a key and a prefix that are not the same backwards.
my $stream_key    = join '', map { chr } 1 .. 32;
my $stream_prefix = join '', map { chr } 101 .. 119;
my $stream_sealed = (Picture::Lock::_stream_seal($stream_key, $stream_prefix, $text))[1];
# A locked file, for the functions that open one, and a new name for every
# call that makes something. A locked file may not ask for less than 8 MiB.
# The two rows that draw random bytes ask first for the system's own source:
# a row before them that died may have left a scripted one in its place.
$Picture::Lock::MEMORY = 8192;
$Picture::Lock::PASSES = 1;
my @opens  = (image_bytes => $png, clicks => $text_clicks);
my $locked = "$dir/locked.piclock";
Picture::Lock->lock(directory => "$dir/tree", to => $locked, @opens) if Picture::Lock::_container_supported();
my $named  = 0;
my $new    = sub { return "$dir/new" . ++$named };
my $copied = sub {
    my ($from) = @_;
    my $path = "$dir/copy" . ++$named;
    open my $in, '<:raw', $from or return $path;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    local $/;
    print {$out} scalar <$in>;
    close $out;
    return $path;
};
my $copy   = sub { $copied->($locked) };
# The same for what is not a directory locked with one picture: bytes locked
# with a list of two pictures, and one file with its picture inside, which
# takes eight clicks where it has no passphrase.
$Picture::Lock::MEMORY_INSIDE = 8192;
my $eight  = "$text_clicks 200,200 700,700 1500,900";
my @set    = ({ image_bytes => $png, clicks => $text_clicks }, { image => "$dir/a.png", clicks => '40,60 300,220' });
my ($in_a_set, $baked, $baked_file) = ('', '', "$dir/baked.piclock");
if (Picture::Lock::_container_supported()) {
    $in_a_set = Picture::Lock->lock(data => 'what is held', pictures => \@set, passphrase => 'a passphrase');
    $baked    = Picture::Lock->lock(data => 'what is held', image_bytes => $png, clicks => $eight, bake => 1);
    Picture::Lock->lock(file => "$dir/a.png", to => $baked_file, image_bytes => $png, clicks => $eight, bake => 1);
}
my $copy_baked = sub { $copied->($baked_file) };
# One file that keeps its name is unlocked beside its locked file, so each
# call is given a copy of the locked file in a directory of its own.
my $beside = sub {
    my $room = "$dir/room" . ++$named;
    mkdir $room or die "cannot make $room: $!";
    my $path = "$room/kept.piclock";
    open my $in, '<:raw', $baked_file or return $path;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    local $/;
    print {$out} scalar <$in>;
    close $out;
    return $path;
};
my $info   = sub {
    my $said = Picture::Lock::info(@_);
    return join ' ', map { my $of = $said->{$_}; "$_ " . (ref $of ? join('+', map { join '/', map { $_ // '' } @$_{qw(clicks radius length)} } @$of) : $of) } sort keys %$said;
};
my $filled = 0;
my $empty = sub {
    my $made = "$dir/filled/" . ++$filled;
    mkdir $made or die "cannot make $made: $!";
    return $made;
};

# Three rows whose answer has to turn on the value they are given, or the row
# says nothing: whether random bytes then fail, and whether memory then does.
my $random_fails = sub {
    Picture::Lock::_random_fails(@_);
    my $drawn = eval { Picture::Lock::_random(8); 1 } ? 'drawn' : 'refused';
    Picture::Lock::_random_fails(0);
    return $drawn;
};
my $allocator_hook = sub {
    Picture::Lock::_allocator_hook(@_);
    my $had = eval { Picture::Lock::_image_file("$dir/a.png"); 1 } ? 'had' : 'refused';
    Picture::Lock::_allocator_restore();
    return $had;
};

# The command writes to the standard output and error of the process itself,
# so both are turned away for as long as it runs, and its status is the answer.
my $command = sub {
    open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDOUT, '>', File::Spec->devnull or die "cannot turn standard output away: $!";
    open STDERR, '>', File::Spec->devnull or die "cannot turn standard error away: $!";
    my $status = eval { Picture::Lock::CLI::run(@_) };
    my $died = $@;
    open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
    open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
    die $died unless defined $status;
    return $status;
};

# add gives back the scalar it was called on, and reading that would be a
# second fetch, so what it did is read from the object itself.
my $made;
my @calls = (
    [ 'Picture::Lock::_random',                sub { length Picture::Lock::_random(@_) }, 24 ],
    [ 'Picture::Lock::_random_fails',          $random_fails, 0 ],
    [ 'Picture::Lock::_random_fails',          $random_fails, 1 ],
    [ 'Picture::Lock::_allocator_hook',        $allocator_hook, -1 ],
    [ 'Picture::Lock::_allocator_hook',        $allocator_hook, 0 ],
    [ 'Picture::Lock::compress',               \&Picture::Lock::compress, $text ],
    [ 'Picture::Lock::decompress',             \&Picture::Lock::decompress, $block, length $text ],
    [ 'Picture::Lock::_lz4_plausible',         \&Picture::Lock::_lz4_plausible, 10, 100 ],
    [ 'Picture::Lock::_lz4_bound',             \&Picture::Lock::_lz4_bound, 100 ],
    [ 'Picture::Lock::_lz4_compress_into',     \&Picture::Lock::_lz4_compress_into, $text, 64 ],
    [ 'Picture::Lock::_image_hash',            \&Picture::Lock::_image_hash, $png ],
    [ 'Picture::Lock::_image_size',            \&Picture::Lock::_image_size, $png ],
    [ 'Picture::Lock::_image_chunks',          \&Picture::Lock::_image_chunks, substr($png, 0, 9), substr($png, 9) ],
    [ 'Picture::Lock::_image_file',            \&Picture::Lock::_image_file, "$dir/a.png" ],
    [ 'Picture::Lock::_clicks_enrol',          \&Picture::Lock::_clicks_enrol, \@clicks, 1920, 1080, 19 ],
    [ 'Picture::Lock::_clicks_locate',         \&Picture::Lock::_clicks_locate, \@clicks, 1920, 1080, 19, $offsets ],
    [ 'Picture::Lock::_clicks_default_radius', \&Picture::Lock::_clicks_default_radius, 1920, 1080 ],
    [ 'Picture::Lock::_radius_fits',           \&Picture::Lock::_radius_fits, 13 ],
    [ 'Picture::Lock::_random_script',         sub { Picture::Lock::_random_script(@_); my $left = Picture::Lock::_random_script_left(); Picture::Lock::_random_fails(0); $left }, 'abcdef' ],
    [ 'Picture::Lock::_unlock_key',            \&Picture::Lock::_unlock_key,
        purpose => 'container', encoded => $encoded, passphrase => 'a passphrase', image_hash => $hash,
        salt => 's' x 16, memory => 16, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::_stream_key',            \&Picture::Lock::_stream_key, 'M' x 32 ],
    [ 'Picture::Lock::_header_build',          \&Picture::Lock::_header_build,
        image_hash => $hash, clicks => \@clicks, passphrase => 'a passphrase', @grid, @cost, limits => \@limits, @seed ],
    [ 'Picture::Lock::_header_make',           sub { Picture::Lock::_random_script($script); my @made = Picture::Lock::_header_make(@_); Picture::Lock::_random_fails(0); @made },
        image_hash => $hash, clicks => \@clicks, passphrase => 'a passphrase', @grid, @cost, limits => \@limits ],
    [ 'Picture::Lock::_header_read',           \&Picture::Lock::_header_read, $header, limits => \@limits ],
    [ 'Picture::Lock::_header_open',           \&Picture::Lock::_header_open, $header,
        image_hash => $hash, clicks => \@clicks, passphrase => 'a passphrase', longer => 1920, limits => \@limits ],
    [ 'Picture::Lock::generate_password',      sub { Picture::Lock::_random_script($script); my $made = Picture::Lock::generate_password(@_); Picture::Lock::_random_fails(0); $made },
        image_bytes => $png, clicks => $text_clicks, radius => 13, memory => 1024, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::picture',                \&Picture::Lock::picture, image_bytes => $png ],
    [ 'Picture::Lock::validate_password',      \&Picture::Lock::validate_password, $stored, image_bytes => $png, clicks => $text_clicks ],
    [ 'Picture::Lock::needs_rehash',           \&Picture::Lock::needs_rehash, $stored, memory => 2048, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::rehash_password',        sub { Picture::Lock::_random_script($script); my $made = Picture::Lock::rehash_password(@_); Picture::Lock::_random_fails(0); $made },
        $stored, image_bytes => $png, clicks => $text_clicks, memory => 2048, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::dummy_validate',         \&Picture::Lock::dummy_validate, memory => 1024, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::calibrate',              sub { my $got = Picture::Lock::calibrate(@_); join ' ', map { "$_ $got->{$_}" } qw(memory passes lanes most stopped tries) },
        'Picture::Lock', seconds => 60, passes => 1, lanes => 1, most => 8192 ],
    [ 'Picture::Lock::_password_build',        \&Picture::Lock::_password_build,
        image_hash => $hash, clicks => $text_clicks, radius => 13, width => 1920, height => 1080,
        memory => 16, passes => 1, lanes => 1, limits => \@limits, salt => 's' x 16 ],
    [ 'Picture::Lock::_password_read',         \&Picture::Lock::_password_read, $stored ],
    [ 'Picture::Lock::_password_validate',     \&Picture::Lock::_password_validate, $stored, image_hash => Picture::Lock::_image_hash($png), clicks => $text_clicks, longer => 1920 ],
    [ 'Picture::Lock::_password_rehash',       sub { Picture::Lock::_random_script($script); my @made = Picture::Lock::_password_rehash(@_); Picture::Lock::_random_fails(0); @made },
        $stored, image_hash => Picture::Lock::_image_hash($png), clicks => $text_clicks, longer => 1920, memory => 2048, passes => 1, lanes => 1 ],
    [ 'Picture::Lock::_password_stale',        \&Picture::Lock::_password_stale, $stored, memory => 2048, passes => 1 ],
    [ 'Picture::Lock::_password_dummy',        \&Picture::Lock::_password_dummy, memory => 16, passes => 1, lanes => 1, limits => \@limits ],
    [ 'Picture::Lock::_clicks_parse',          \&Picture::Lock::_clicks_parse, $text_clicks ],
    [ 'Picture::Lock::_base64url_encode',      \&Picture::Lock::_base64url_encode, 'some bytes' ],
    [ 'Picture::Lock::_base64url_decode',      \&Picture::Lock::_base64url_decode, 'c29tZSBieXRlcw', 10 ],
    [ 'Picture::Lock::_header_rekey',          sub { Picture::Lock::_random_script($script); my $made = Picture::Lock::_header_rekey(@_); Picture::Lock::_random_fails(0); $made },
        $header, image_hash => $hash, clicks => \@clicks, passphrase => 'a passphrase', longer => 1920, limits => \@limits,
        new_image_hash => $hash, new_clicks => [ reverse @clicks ], new_passphrase => 'another', @grid, @cost ],
    [ 'Picture::Lock::_tree_encode',           \&Picture::Lock::_tree_encode, @tree ],
    [ 'Picture::Lock::_tree_list',             \&Picture::Lock::_tree_list, $stream, 16 ],
    [ 'Picture::Lock::_tree_check',            \&Picture::Lock::_tree_check, "$dir/tree" ],
    [ 'Picture::Lock::_tree_pack',             \&Picture::Lock::_tree_pack, "$dir/tree", leave_out => "$dir/tree/out.piclock" ],
    [ 'Picture::Lock::_tree_unpack',           \&Picture::Lock::_tree_unpack, $stream, $empty, 16 ],
    [ 'Picture::Lock::_clock_bits',            \&Picture::Lock::_clock_bits, 0 ],
    [ 'Picture::Lock::_clock_begins',          \&Picture::Lock::_clock_begins, 0 ],
    [ 'Picture::Lock::_name_folded',           \&Picture::Lock::_name_folded, 'Readme.txt' ],
    [ 'Picture::Lock::_name_windows',          \&Picture::Lock::_name_windows, 'Readme.txt' ],
    [ 'Picture::Lock::_portable',              \&Picture::Lock::_portable, $stream ],
    [ 'Picture::Lock::_padme',                 \&Picture::Lock::_padme, 100000 ],
    [ 'Picture::Lock::lock',                   sub { Picture::Lock::_random_fails(0); my $made = Picture::Lock::lock(@_); "$made->{records} $made->{bytes}" },
        'Picture::Lock', directory => "$dir/tree", to => $new, @opens ],
    [ 'Picture::Lock::unlock',                 sub { my $made = Picture::Lock::unlock(@_); "$made->{records} $made->{bytes}" },
        'Picture::Lock', from => $locked, to => $new, @opens ],
    [ 'Picture::Lock::verify',                 sub { my $made = Picture::Lock::verify(@_); "$made->{records} $made->{bytes}" },
        'Picture::Lock', from => $locked, @opens ],
    [ 'Picture::Lock::list',                   sub { join ' ', map { "$_->{type} $_->{path}" } @{ Picture::Lock::list(@_) } },
        'Picture::Lock', from => $locked, @opens ],
    [ 'Picture::Lock::rekey',                  sub { Picture::Lock::_random_fails(0); Picture::Lock::rekey(@_) },
        'Picture::Lock', file => $copy, @opens, new_passphrase => 'another' ],
    [ 'Picture::Lock::info',                   $info, 'Picture::Lock', $locked ],
    [ 'Picture::Lock::info',                   $info, 'Picture::Lock', locked => $baked ],
    [ 'Picture::Lock::pictures',               sub { join ' ', map { length } Picture::Lock::pictures(@_) }, 'Picture::Lock', locked => $baked ],
    [ 'Picture::Lock::pictures',               sub { join ' ', map { length } Picture::Lock::pictures(@_) }, 'Picture::Lock', $baked_file ],
    [ 'Picture::Lock::lock',                   sub { Picture::Lock::_random_fails(0); length Picture::Lock::lock(@_) },
        'Picture::Lock', data => 'what is held', pictures => \@set, passphrase => 'a passphrase' ],
    [ 'Picture::Lock::lock',                   sub { Picture::Lock::_random_fails(0); my $made = Picture::Lock::lock(@_); "$made->{records} $made->{bytes}" },
        'Picture::Lock', file => "$dir/a.png", to => $new, image => "$dir/a.png", clicks => $eight, bake => 1 ],
    [ 'Picture::Lock::lock',                   sub { Picture::Lock::_random_fails(0); my $made = Picture::Lock::lock(@_); "$made->{records} $made->{bytes} $made->{name}" },
        'Picture::Lock', file => "$dir/a.png", to => $new, name => 'another name.png', image => "$dir/a.png", clicks => $eight, bake => 1 ],
    [ 'Picture::Lock::unlock',                 sub { my $made = Picture::Lock::unlock(@_); "$made->{records} $made->{bytes} $made->{holds} $made->{name}" },
        'Picture::Lock', from => $beside, clicks => $eight ],
    [ 'Picture::Lock::unlock',                 \&Picture::Lock::unlock, 'Picture::Lock', locked => $baked, clicks => $eight ],
    [ 'Picture::Lock::unlock',                 sub { my $made = Picture::Lock::unlock(@_); "$made->{records} $made->{bytes} $made->{holds}" },
        'Picture::Lock', from => $baked_file, to => $new, pictures => [ { clicks => $eight } ] ],
    [ 'Picture::Lock::verify',                 sub { my $made = Picture::Lock::verify(@_); "$made->{records} $made->{bytes} $made->{holds}" },
        'Picture::Lock', locked => $in_a_set, pictures => \@set, passphrase => 'a passphrase' ],
    [ 'Picture::Lock::list',                   sub { join ' ', map { "$_->{type} $_->{size}" } @{ Picture::Lock::list(@_) } },
        'Picture::Lock', locked => $in_a_set, pictures => \@set, passphrase => 'a passphrase' ],
    [ 'Picture::Lock::rekey',                  sub { Picture::Lock::_random_fails(0); Picture::Lock::rekey(@_) },
        'Picture::Lock', file => $copy_baked, clicks => $eight, new_passphrase => 'another', bake => 0 ],
    [ 'Picture::Lock::rekey',                  sub { Picture::Lock::_random_fails(0); Picture::Lock::rekey(@_) },
        'Picture::Lock', file => $copy, @opens, new_pictures => \@set, new_passphrase => 'another', bake => 1 ],
    [ 'Picture::Lock::_container_hook',        sub { Picture::Lock::_container_hook(@_); scalar(() = Picture::Lock::_container_steps()) },
        at => 3, how => 'count' ],
    [ 'Picture::Lock::_stream_seal',           \&Picture::Lock::_stream_seal, $stream_key, $stream_prefix, $text, piece => 16, first => 12 ],
    [ 'Picture::Lock::_stream_open',           \&Picture::Lock::_stream_open, $stream_key, $stream_prefix, $stream_sealed, piece => 16, first => 0 ],
    [ 'Picture::Lock::_abi_ptr',               sub { Picture::Lock::_abi_ptr(@_) != 0 ? 'a table' : 'none' }, 1, 16 ],
    [ 'Picture::Lock::_pixels',                \&Picture::Lock::_pixels, $pixel, 4 ],
    [ 'Picture::Lock::Picker::_view',          \&Picture::Lock::Picker::_view, 61, 43, 1, 80, 23, 30, 20, 4, 16 ],
    [ 'Picture::Lock::Picker::_press',         \&Picture::Lock::Picker::_press, 40, 10, 61, 43, 1, 80, 23 ],
    [ 'Picture::Lock::Picker::_cell',          \&Picture::Lock::Picker::_cell, 30, 20, 61, 43, 1, 80, 23 ],
    [ 'Picture::Lock::Picker::_image',         \&Picture::Lock::Picker::_image, $pixel, 2, 2, 1, 1, 1, 8, 4 ],
    [ 'Picture::Lock::Picker::_session',       sub { my @got = Picture::Lock::Picker::_session(@_); ($got[0], $got[1], scalar @{ $got[2] }, $got[3]) },
        image_bytes => $pixel, script => ['q'], cols => 8, rows => 4, count => 4, radius => 4, colours => 1, pictures => 0 ],
    [ 'Picture::Lock::CLI::run',               $command, 'Picture::Lock::CLI', 'info', "$dir/a.png" ],
    [ 'Picture::Lock::CLI::usage',             sub { length Picture::Lock::CLI::usage(@_) }, 'Picture::Lock::CLI' ],
);

# The ones with nothing to pass, what perl calls for itself, and the one that
# draws on the terminal and waits for a person, which t/72-picker.t tries
# where there is no terminal.
my %apart = map { $_ => 1 } qw(
    Picture::Lock::_allocator_restore Picture::Lock::_allocator_calls
    Picture::Lock::_allocator_live Picture::Lock::bootstrap
    Picture::Lock::_container_limits Picture::Lock::_container_cost Picture::Lock::_random_script_left
    Picture::Lock::_password_limits Picture::Lock::_password_cost
    Picture::Lock::_errors Picture::Lock::_error_count Picture::Lock::_image_tells_files
    Picture::Lock::_tree_supported Picture::Lock::_container_supported Picture::Lock::_container_steps
    Picture::Lock::_abi_version Picture::Lock::_pixels_here Picture::Lock::import
    Picture::Lock::_portable_unicode
    Picture::Lock::Picker::pick Picture::Lock::Picker::_here Picture::Lock::Picker::import
);

{
    my %listed = map { $_->[0] => 1 } @calls;
    my @missed;
    for my $space ('Picture::Lock', 'Picture::Lock::CLI', 'Picture::Lock::Picker') {
        no strict 'refs';
        for my $name (sort keys %{"${space}::"}) {
            next unless ref \${"${space}::"}{$name} eq 'GLOB';
            my $code = *{"${space}::$name"}{CODE} or next;
            next unless B::svref_2object($code)->XSUB;
            push @missed, "${space}::$name" unless $listed{"${space}::$name"} || $apart{"${space}::$name"};
        }
    }
    is_deeply(\@missed, [], 'every function of the engine is in the list below, or is set apart with a reason');
    cmp_ok(scalar @calls, '>=', 84, 'and the list is the size it was');
}

# A code reference among the arguments makes a fresh value for each call.
sub fresh { map { ref $_ eq 'CODE' ? $_->() : $_ } @_ }

{
    my (@plain_died, @differ, @fetches, $tried);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        my $plain = outcome($code, fresh(@spec));
        push @plain_died, "$name: $plain" if $plain =~ /\Adied/;
        for my $at (0 .. $#spec) {
            my @args = fresh(@spec);
            my $value = $args[$at];
            undef $args[$at];
            tie $args[$at], $tied, $value;
            my $got = outcome($code, @args);
            my $fetched = tied($args[$at])->{fetched};
            untie $args[$at];
            $tried++;
            push @differ,  "$name, argument $at: $got" if $got ne $plain;
            push @fetches, "$name, argument $at: $fetched" if $fetched != 1;
        }
    }
    is_deeply(\@plain_died, [], 'every call in the list is one that works');
    is_deeply(\@differ, [], "each of $tried arguments given as a tied scalar is answered as the plain value is");
    is_deeply(\@fetches, [], 'and each was fetched once');
}

# ---- reading one argument changes another -------------------------------- #

my $runs = 'Picture::Lock::Runs';
{
    no strict 'refs';
    *{"${runs}::TIESCALAR"} = sub { return bless { code => $_[1] }, $_[0] };
    *{"${runs}::FETCH"}     = sub { return $_[0]{code}->() };
}

{
    # Reading an argument can run Perl code, and that code can put another
    # value in another argument, in a new place in memory. Whatever a door
    # then answers must be what it answers for the argument as it was, or as
    # it was left: never for bytes that are no longer anyone's.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    $args[$i] = $other . ('.' x 70_000);
                    substr($args[$i], length $other) = '';
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                $tried++;
                push @neither, "$name, argument $j changes argument $i: $got" unless $fine{$got};
            }
        }
    }
    is_deeply(\@neither, [], "in $tried calls where reading one argument replaced another, the answer is for the old value or the new");
}

{
    # The reading of one argument can also TIE another, one that was read
    # already and was plain when it was. Nothing may then be fetched from it
    # a second time, late, with a pointer already taken into a third.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    tie $args[$i], $runs, sub { return $other . ('.' x 70_000) x 0 };
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                untie $args[$i];
                $tried++;
                push @neither, "$name, argument $j ties argument $i: $got"
                    unless $fine{$got} || $got =~ /\Adied: (?:\w+: )?an argument was changed while the others were being read/;
            }
        }
    }
    is_deeply(\@neither, [], "in $tried calls where reading one argument tied another, the answer is for the old value or the new, or the call is refused");
}

{
    # A number given as text is read as the text says, and never as the
    # floating point number nearest to it.
    my @four = ([10, 10], [200, 20], [30, 300], [350, 350]);
    my $base = unpack 'H*', (Picture::Lock::_clicks_enrol(\@four, 400, 400, 5))[1];
    my (@not_ten, @taken);
    for my $spelt ('10', ' 10', '10 ', "10\n", "\t10", '+10', '10.', '10.0', '10.000', '010', '0010') {
        my $got = eval { unpack 'H*', (Picture::Lock::_clicks_enrol([ [ $spelt, 10 ], @four[ 1 .. 3 ] ], 400, 400, 5))[1] };
        push @not_ten, "'$spelt': " . ($got // $@) unless defined $got && $got eq $base;
    }
    is_deeply(\@not_ten, [], 'ten is ten however it is spelt: with spaces round it, a sign, noughts before it or a point and noughts after it');
    for my $spelt ('10.00000000000000000001', '9.99999999999999999999', '1e1', '1.0e1', '1E1', '0x0a', '0b1010', '10abc', '', ' ', '.',
            '-', '+', '1 0', '10.5', '10.01', '.10', 'ten', '1_0', "10\0", '10,0', "\x{661}\x{660}", '9007199254740993', '1' x 30) {
        my $got = eval { unpack 'H*', (Picture::Lock::_clicks_enrol([ [ $spelt, 10 ], @four[ 1 .. 3 ] ], 400, 400, 5))[1] };
        push @taken, "'$spelt' was taken" if defined $got;
        push @taken, "'$spelt': $@" if !defined $got && $@ !~ /\Aa click is two whole numbers at /;
    }
    is_deeply(\@taken, [], 'and text that says anything else is not a number: a fraction that only rounds to a whole number, an exponent, a word');
    my @objects = grep { !/\Adied: .*(?:whole number|needs the length the block decodes to)/s }
        outcome(\&Picture::Lock::_clicks_enrol, [ [ Math::BigInt->new(10), 10 ], @four[ 1 .. 3 ] ], 400, 400, 5),
        outcome(\&Picture::Lock::_clicks_enrol, \@four, Math::BigInt->new(400), 400, 5),
        outcome(\&Picture::Lock::decompress, $block, Math::BigInt->new(length $text));
    is_deeply(\@objects, [], 'a reference is not a number at any door, whatever it would turn itself into');
}

{
    # A FETCH that dies is the caller's death, passed on, from every argument.
    my (@other, $tried);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $j (0 .. $#spec) {
            my @args = fresh(@spec);
            undef $args[$j];
            tie $args[$j], $runs, sub { die "the fetch died\n" };
            my $got = outcome($code, @args);
            untie $args[$j];
            $tried++;
            push @other, "$name, argument $j: $got"
                if $got ne "died: the fetch died\n" && $got ne 'gave ' . unpack('H*', "refused: the fetch died\n");
        }
    }
    is_deeply(\@other, [], "each of $tried arguments whose reading dies takes the call with it, and nothing else happens");
}

{
    # A click whose reading empties the list it is in.
    my @list = map { [ @$_ ] } @clicks;
    tie $list[2][1], $runs, sub { @list = (); return 901 };
    like(outcome(\&Picture::Lock::_clicks_enrol, \@list, 1920, 1080, 19),
        qr/\Adied: clicks are an array of \[x, y\] pairs/,
        'a click whose reading empties the list leaves a list that is refused');
    my @pairs = map { [ @$_ ] } @clicks;
    my $outer = \@pairs;
    tie $pairs[1][0], $runs, sub { $outer = undef; @pairs = (); return 1310 };
    like(outcome(\&Picture::Lock::_clicks_enrol, $outer, 1920, 1080, 19),
        qr/\A(?:gave |died: clicks are an array)/,
        'and one whose reading lets go of the list itself does no worse');
}

# ---- a number in a capture variable ---------------------------------------- #

{
    # A capture variable keeps the flags of its last reading, so it is read
    # as undef first.
    my $stale = sub { 'x' =~ /x|(y)/ or die 'the pattern did not match'; my $read = $1; return };
    "$block" =~ /\A(.*)\z/s or die 'the pattern did not match';
    my $packed = $1;
    $stale->();
    '80 bytes' =~ /(\d+)/ or die 'the pattern did not match';
    is(Picture::Lock::decompress($packed, $1), $text, 'a length given to decompress in $1 is a length');
}

# ---- an object that turns itself into a string ---------------------------- #

{
    my $path = bless { text => "$dir/a.png", said => 0 }, $stood;
    is(outcome(\&Picture::Lock::_image_file, $path), outcome(\&Picture::Lock::_image_file, "$dir/a.png"),
        'a path may be an object that turns itself into a string');
    is($path->{said}, 1, 'which it is asked to do once');
}

# ---- clicks from a tied array --------------------------------------------- #

{
    require Tie::Array;
    my $plain = outcome(\&Picture::Lock::_clicks_enrol, \@clicks, 1920, 1080, 19);
    tie my @outer, 'Tie::StdArray';
    @outer = map { [ @$_ ] } @clicks;
    is(outcome(\&Picture::Lock::_clicks_enrol, \@outer, 1920, 1080, 19), $plain, 'clicks in a tied array are the same clicks');

    my @inner;
    for my $click (@clicks) {
        tie my @pair, 'Tie::StdArray';
        @pair = @$click;
        push @inner, \@pair;
    }
    is(outcome(\&Picture::Lock::_clicks_enrol, \@inner, 1920, 1080, 19), $plain, 'and so are clicks that are each a tied pair');

    my @held = map { [ @$_ ] } @$offsets;
    tie my @kept, 'Tie::StdArray';
    @kept = @held;
    is(outcome(\&Picture::Lock::_clicks_locate, \@inner, 1920, 1080, 19, \@kept),
       outcome(\&Picture::Lock::_clicks_locate, \@clicks, 1920, 1080, 19, $offsets),
       'tied clicks are found again under tied offsets');
}

done_testing;

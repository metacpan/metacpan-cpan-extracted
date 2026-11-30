#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();

# tools/oracle/front.py opens the front of a locked file from the Phase 20
# contract alone, with python's hashlib for BLAKE2b and the openssl command
# for Argon2id, ChaCha20 and Poly1305, and with nothing of this dist. Here
# every locked file that ships is put to it: the five of t/53-kept.t, which
# hold one file or bytes, take several pictures or have their pictures
# inside, and the one of Phase 12, which the same reading must open too.
# tools/ is kept beside the source and is not in the tarball.

my $front = 'tools/oracle/front.py';
plan skip_all => "$front is not here" unless -f $front;
plan skip_all => 'JSON::PP is not here' unless eval { require JSON::PP; 1 };

sub found {
    my ($tool) = @_;
    my ($where) = grep { -x "$_/$tool" } split /:/, $ENV{PATH} // '';
    return $where;
}
plan skip_all => 'python3 is not here' unless found('python3');
plan skip_all => 'openssl is not here' unless found('openssl');
plan skip_all => 'this openssl has no Argon2id (3.2 or later is needed)'
    unless `openssl list -kdf-algorithms 2>&1` =~ /ARGON2ID/i;

require './t/kept-kinds.pl';

my $json = JSON::PP->new->canonical;
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $runs = 0;

# What the oracle says of a file and of what is offered to open it.
sub asked {
    my ($file, $spec) = @_;
    my $path = "$dir/spec" . ++$runs;
    open my $out, '>', $path or die "cannot write $path: $!";
    print {$out} $json->encode($spec);
    close $out or die "cannot write $path: $!";
    my $said = `python3 "$front" "$file" "$path" 2>&1`;
    return eval { $json->decode($said) } // { why => "the oracle said: $said" };
}

# The words that open a file, as the oracle is given them: every picture
# with its clicks, and its bytes where the file does not have them. A run of
# clicks is dealt out by how many each picture takes.
sub spec_of {
    my ($case) = @_;
    my %words = @{ $case->{opens} };
    my @takes = map { $_->[0] } @{ $case->{pictures} };
    my @pictures;
    if ($words{pictures}) {
        @pictures = map { { clicks => $_->{clicks}, bytes => unpack('H*', $_->{image_bytes}) } } @{ $words{pictures} };
    }
    elsif (defined $words{image_bytes}) {
        @pictures = ({ clicks => $words{clicks}, bytes => unpack('H*', $words{image_bytes}) });
    }
    else {
        my @run = @{ $words{clicks} };
        @pictures = map { { clicks => [ splice @run, 0, $_ ] } } @takes;
    }
    return { pictures => \@pictures, (defined $words{passphrase} ? (passphrase => unpack('H*', $words{passphrase})) : ()) };
}

my %holds = (directory => 0, file => 1, bytes => 2);

for my $case (kept_kinds()) {
    my ($name, $file) = @$case{qw(name file)};
    my $spec = spec_of($case);
    my $said = asked($file, $spec);
    ok($said->{opens}, "$name: the oracle opens it with what opens it") or diag $said->{why};
    ok($said->{chunk}, "$name: and the key it then has seals the first chunk, which begins where the contract says");
    is(join(' ', map { $_ // 'undef' } @$said{qw(holds pictures)}, $said->{inside} ? 1 : 0), join(' ', $holds{ $case->{holds} }, scalar @{ $case->{pictures} }, $case->{inside}),
        "$name: it reads what the file holds, how many pictures it takes, and where they are");
    is_deeply($said->{found}, [ map { unpack 'H*', $_ } @{ $case->{inside_bytes} // [] } ], "$name: and the pictures it has inside it");

    # One click, the last of the last picture, moved well away.
    my $moved = $json->decode($json->encode($spec));
    $moved->{pictures}[-1]{clicks}[-1][0] = ($moved->{pictures}[-1]{clicks}[-1][0] + 300) % 700;
    $said = asked($file, $moved);
    is(join('|', $said->{opens} ? 'opens' : 'shut', $said->{why} // ''), 'shut|cannot unlock', "$name: with one click moved the oracle cannot unlock it");

    if (@{ $spec->{pictures} } > 1) {
        my $turned = $json->decode($json->encode($spec));
        @{ $turned->{pictures} } = reverse @{ $turned->{pictures} };
        $said = asked($file, $turned);
        ok(!$said->{opens}, "$name: nor with its pictures the other way round") or diag 'it opened';
    }
}

# The file of Phase 12 is a front with nothing after its header.
{
    my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
    my $said = asked('t/data/locked-v1.piclock', { pictures => [ { clicks => \@clicks, bytes => unpack('H*', 'the picture'), longer => 1920 } ] });
    ok($said->{opens} && $said->{chunk}, 'the file of Phase 12 is read as a front with nothing after its header, and opens with its picture and clicks') or diag $said->{why};
    is(join(' ', map { $_ // 'undef' } @$said{qw(holds pictures)}, $said->{inside} ? 1 : 0), '0 1 0', 'it holds a directory, takes one picture and has none inside');
    $said = asked('t/data/locked-v1.piclock', { pictures => [ { clicks => \@clicks, bytes => unpack('H*', 'another picture'), longer => 1920 } ] });
    is($said->{why} // '', 'cannot unlock', 'and another picture does not open it');
    $said = asked('t/data/locked-v1.piclock', { pictures => [ { clicks => \@clicks, bytes => unpack('H*', 'the picture'), longer => 431 } ] });
    is($said->{why} // '', 'cannot unlock', 'nor does its own, said to be too short for sixteen cells');
}

done_testing;

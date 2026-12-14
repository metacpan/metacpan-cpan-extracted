#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames qw(meta);
use Video::Kaleidoscope qw(kaleidoscope);

# The recipe: asked for, a video says how it was made, as keys. What the
# keys say is enough to make the kaleidoscope again, which is done here
# for each kind of kaleidoscope there is.

eval { alarm 600 };

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub bytes_of { my ($file) = @_; open my $in, '<:raw', $file or die "cannot read $file: $!"; local $/; return scalar <$in> }
sub said { my ($code) = @_; return '' if eval { $code->(); 1 }; my $words = $@; $words =~ s/ at \S+ line \d+\.\n\z//; return $words }

# The arguments of kaleidoscope, from the keys of a file. A key that is
# text is read as characters, and a seed is the bytes of them.
sub arguments {
    my ($file) = @_;
    my $keys = meta($file)->{keys};
    my (%given, @seeds);
    for my $name (sort keys %$keys) {
        my ($what) = $name =~ /\Akaleidoscope\.(.+)\z/ or next;
        my $value = $keys->{$name};
        if ($what eq 'version' || $what eq 'seeds') {
            next;
        } elsif ($what eq 'colours') {
            $given{colours} = [ split ' ', $value ];
        } elsif ($what eq 'rate') {
            $given{rate} = $value =~ m{/} ? [ split m{/}, $value ] : $value;
        } elsif ($what =~ /\Aseed(?:\.(\d+))?\z/) {
            my $seed = ref $value ? $value->{value} : $value;
            utf8::encode($seed) unless ref $value;
            if (defined $1) { $seeds[ $1 - 1 ]{seed} = $seed } else { $given{seed} = $seed }
        } elsif ($what =~ /\Aseed\.(\d+)\.(\w+)\z/) {
            $seeds[ $1 - 1 ]{$2} = $value;
        } else {
            $given{$what} = $value;
        }
    }
    $given{seeds} = \@seeds if @seeds;
    return %given;
}

my @colours = ('#ff0044', 'fd0', '#0B3D91');
my %small = (colours => \@colours, size => 32, seconds => 1);
my @kinds = (
    [ 'one seed', %small, seed => 'tulip' ],
    [ 'one seed with everything a flat seed may be told', %small, seed => 'amber', mirrors => 'rosette 7', shapes => 9, motion => 2, quality => 40, rate => 12, blend => 0 ],
    [ 'a rate of two numbers and a frame that is not square', colours => \@colours, seed => 'glass', width => 48, height => 32, seconds => 1, rate => [ 30000, 1001 ] ],
    [ 'a chain: a seed, a seed with its seconds, and a seed with settings of its own', %small, blend => 0,
      seeds => [ 'tulip', [ 'amber', 2 ], { seed => 'glass', tube => 1, length => 300, eye => 'still' } ] ],
    [ 'a chain all solid but for one seed that says it is not', %small, solid => 1, depth => 2, seeds => [ 'tulip', { seed => 'amber', solid => 0 } ] ],
    [ 'a solid kaleidoscope', %small, seed => 'tulip', solid => 1, depth => 2, solids => 3, lens => 80, mirrors => 'box' ],
    [ 'one seen down a tube', %small, seed => 'tulip', tube => 1, length => 250 ],
    [ 'one that zooms in through three realms', %small, seed => 'tulip', zoom => 1, realms => 3, ratio => 2 ],
    [ 'one that zooms in through its seeds', %small, seeds => [ 'tulip', 'amber' ], zoom => 1 ],
    [ 'a seed that is text outside ASCII', %small, seed => "caf\xC3\xA9 \xF0\x9F\x8C\xB7" ],
    [ 'a seed that is no text', %small, seed => "gl\xFF\x00ass" ],
    [ 'a chain with a seed that is no text', %small, seeds => [ "\xC3", 'amber' ] ],
    [ 'a seed of no bytes at all', %small, seed => '' ],
);
for my $kind (@kinds) {
    my ($what, %given) = @$kind;
    my $k = kaleidoscope(%given);
    $k->write(path('made.mp4'), recipe => 1);
    my %read = arguments(path('made.mp4'));
    my $again = eval { kaleidoscope(%read) };
    ok($again, "$what: the keys of its file are arguments kaleidoscope takes") or diag($@);
    next unless $again;
    my $frames = $k->about->{frames};
    is_deeply($again->about, $k->about, 'the kaleidoscope made from them chose what the first chose');
    is(scalar(grep { $again->frame($_) ne $k->frame($_) } 0, int($frames / 3), $frames - 1), 0, 'and three of its frames are the frames of the first');
    $again->write(path('again.mp4'), recipe => 1);
    ok(bytes_of(path('again.mp4')) eq bytes_of(path('made.mp4')), 'written with its own recipe, it is the first file byte for byte');
}

# What the keys are.
{
    my $k = kaleidoscope(%small, seeds => [ 'tulip', [ 'amber', 2 ], { seed => "gl\xFFass", tube => 1, length => 300 } ], rate => [ 30000, 1001 ], blend => 0, threads => 2);
    $k->write(path('keys.mp4'), recipe => 1);
    is_deeply(meta(path('keys.mp4')), { keys => {
        'kaleidoscope.version' => Video::Kaleidoscope->VERSION, 'kaleidoscope.colours' => 'ff0044 ffdd00 0b3d91', 'kaleidoscope.size' => '32', 'kaleidoscope.seconds' => '1',
        'kaleidoscope.rate' => '30000/1001', 'kaleidoscope.blend' => '0', 'kaleidoscope.seeds' => '3', 'kaleidoscope.seed.1' => 'tulip', 'kaleidoscope.seed.2' => 'amber',
        'kaleidoscope.seed.2.seconds' => '2', 'kaleidoscope.seed.3' => { type => 0, value => "gl\xFFass" }, 'kaleidoscope.seed.3.tube' => '1', 'kaleidoscope.seed.3.length' => '300',
    } }, 'a chain says its version, its colours as six digits each, each argument it was given, and each seed with what that seed said for itself');
    ok(!grep({ /threads/ } keys %{ meta(path('keys.mp4'))->{keys} }), 'on how many threads it was drawn is in no file');

    my @list = ('tulip', 'amber');
    my $from = kaleidoscope(%small, seeds => \@list);
    @list = ('glass');
    $colours[0] = '#000000';
    $from->write(path('kept.mp4'), recipe => 1);
    my $keys = meta(path('kept.mp4'))->{keys};
    is_deeply([ @$keys{qw(kaleidoscope.seeds kaleidoscope.seed.1 kaleidoscope.seed.2 kaleidoscope.colours)} ], [ 2, 'tulip', 'amber', 'ff0044 ffdd00 0b3d91' ],
              'a list of the caller\'s changed after the kaleidoscope was made changes no recipe');
    $colours[0] = '#ff0044';
}

# Asked for or not, and beside what else is said.
{
    my $k = kaleidoscope(%small, seed => 'tulip');
    $k->write(path('plain.mp4'));
    $k->write(path('no.mp4'), recipe => 0);
    ok(bytes_of(path('no.mp4')) eq bytes_of(path('plain.mp4')), 'a recipe that is not asked for is not written');
    $k->write(path('both.mp4'), recipe => 1, meta => { title => 'Tulip', keys => { 'org.example.mine' => 'yes' } });
    my $read = meta(path('both.mp4'));
    is_deeply([ $read->{title}, $read->{keys}{'org.example.mine'}, $read->{keys}{'kaleidoscope.seed'}, scalar keys %{ $read->{keys} } ], [ 'Tulip', 'yes', 'tulip', 6 ],
              'with a title and a key of the caller\'s, each is read beside the recipe');
    $k->write(path('once.mp4'), recipe => 1);
    $k->write(path('twice.mp4'), recipe => 'yes');
    ok(bytes_of(path('once.mp4')) eq bytes_of(path('twice.mp4')), 'written twice with its recipe, it is the same bytes');
    like(said(sub { $k->write(path('x.mp4'), recipe => 1, meta => { keys => { 'kaleidoscope.seed' => 'mine' } } ) }), qr/\Awrite: a key named kaleidoscope\.seed is the recipe's\z/,
         'a key of the caller\'s that is named as the recipe\'s are is refused where the recipe is asked for');
    $k->write(path('named.mp4'), meta => { keys => { 'kaleidoscope.seed' => 'mine' } });
    is_deeply(meta(path('named.mp4')), { keys => { 'kaleidoscope.seed' => 'mine' } }, 'and is written as any key is where it is not');
    like(said(sub { $k->write(path('x.mp4'), recipe => 1, meta => { keys => 'word' } ) }), qr/\Awrite: keys is a hash of names/, 'keys that are no hash are refused in Video::Frames\' words, recipe or none');
    $k->write(path('undef.mp4'), recipe => 1, meta => { keys => undef });
    is(meta(path('undef.mp4'))->{keys}{'kaleidoscope.seed'}, 'tulip', 'and keys that are undef are keys not given');
    ok(!-e path('x.mp4'), 'nothing is at the path of a writing that was refused');
}

done_testing;

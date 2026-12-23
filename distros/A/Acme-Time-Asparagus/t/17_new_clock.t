use strict;
use warnings;
use Test::More;
use File::Path qw(mkpath);
use File::Spec;
use File::Temp qw(tempdir);

# A new clock needs nothing but a JSON file in Acme/Time/Clock under a
# directory on @INC. No module, no change to veggietime.

use Acme::Time::Clock ();

my $dir   = tempdir( CLEANUP => 1 );
my $clock = File::Spec->catdir( $dir, 'Acme', 'Time', 'Clock' );
mkpath($clock);

sub write_clock {
    my ( $file, $text ) = @_;
    my $path = File::Spec->catfile( $clock, $file );
    open( my $fh, '>:raw', $path ) or die "$path: $!";
    print $fh $text;
    close $fh;
}

write_clock( 'words.json', <<'JSON' );
{
  "name": "words",
  "title": "The Word Clock",
  "function": "wordtime",
  "hours": ["One", "Two", "Three", "Four", "Five", "Six",
            "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]
}
JSON

# A file on @INC ahead of the shipped one takes its place, like a module.
write_clock( 'donut.json', <<'JSON' );
{
  "name": "donut",
  "title": "A Better Donut Clock",
  "function": "donuttime",
  "hours": ["Jelly", "Cruller", "Long John", "Fritter", "Bismark", "Beignet",
            "Churro", "Paczki", "Malasada", "Sufganiyah", "Zeppole", "Boston Cream"]
}
JSON

# Files that are not clock names are left alone.
write_clock( 'README.txt',  "not a clock\n" );
write_clock( 'Shout.json',  "{}\n" );
write_clock( 'half-past.json', "{}\n" );

# A directory that cannot be read is passed over. (Root can read it
# anyway, which does no harm.)
my $locked = tempdir( CLEANUP => 1 );
mkpath( File::Spec->catdir( $locked, 'Acme', 'Time', 'Clock' ) );
chmod 0000, File::Spec->catdir( $locked, 'Acme', 'Time', 'Clock' );

# A code reference on @INC is not a directory.
unshift @INC, $dir, $locked, sub { return };

END { chmod 0755, File::Spec->catdir( $locked, 'Acme', 'Time', 'Clock' ) if $locked }

{

    is_deeply( [ eval { Acme::Time::Clock->list } ],
        [qw(asparagus aubergine dimsum donut sushi words)],
        'the new clock is in the list' );

    my $words = eval { Acme::Time::Clock->new('words') };
    is( eval { $words->time('7:45') }, 'Nine before Eight', 'and tells the time' );
    is( eval { $words->untime('Nine before Eight') }, '7:45', 'both ways' );

    is( eval { Acme::Time::Clock->new('donut')->title }, 'A Better Donut Clock',
        'the first donut.json on @INC wins' );

    ok( eval q{
        package Word::Eater;
        use Acme::Time::Clock 'words';
        wordtime('12:00') eq 'Twelve' or die "wrong answer\n";
        1;
    }, 'and exports wordtime' ) or diag $@;
}

# veggietime finds it too.
{

    my $out = File::Spec->catfile( $dir, 'out' );
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ( !$pid ) {
        open STDOUT, '>', $out or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        exec $^X, "-I$dir", '-Ilib', File::Spec->catfile( 'bin', 'veggietime' ), '-c', 'words', '7:45';
        die "exec: $!";
    }
    waitpid $pid, 0;
    open( my $fh, '<', $out ) or die $!;
    my $text = do { local $/; <$fh> };
    close $fh;
    is( $text, "Nine before Eight\n", 'veggietime -c words' );
    is( $? >> 8, 0, 'veggietime -c words: exit 0' );
}

done_testing();

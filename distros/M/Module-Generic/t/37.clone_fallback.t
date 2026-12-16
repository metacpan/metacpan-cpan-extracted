#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Module::Generic - t/clone_fallback.t
## Tests for the _deep_clone fallback in Module::Generic
##----------------------------------------------------------------------------
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Scalar::Util qw( refaddr isweak weaken blessed );
    use Test::More;
    local $@;
    eval{ require Module::Generic };
    BAIL_OUT( "Unable to load Module::Generic: $@" ) if( $@ );
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

BEGIN
{
    require_ok( 'Module::Generic::Clone' ) || BAIL_OUT( "Unable to load Module::Generic::Clone" );
    use_ok( 'Tie::Hash' )  || BAIL_OUT( 'Unable to load Tie::Hash' );
    use_ok( 'Tie::Array' ) || BAIL_OUT( 'Unable to load Tie::Array' );
};

my $shared = [];
my $data = { a => $shared, b => $shared, text => "\x{5929}", undef => undef };
$data->{self} = $data;
$data->{weak} = $data;
weaken( $data->{weak} );
my $copy = Module::Generic::Clone::copy( $data );
isnt( refaddr( $copy ),       refaddr( $data ),      'root copied' );
is( refaddr( $copy->{a} ),    refaddr( $copy->{b} ), 'alias preserved' );
isnt( refaddr( $copy->{a} ),  refaddr( $shared ),    'shared referent copied' );
is( refaddr( $copy->{self} ), refaddr( $copy ),      'cycle preserved' );
ok( isweak( $copy->{weak} ), 'weak reference preserved' );
is( refaddr( $copy->{weak} ), refaddr( $copy ),      'weak reference points to copy' );
is( $copy->{text},            $data->{text},         'Unicode preserved' );
ok( !defined( $copy->{undef} ), 'undef preserved' );
delete( $copy->{self} );
delete( $data->{self} );
is( refaddr( Module::Generic::Clone::copy( $data, 0 ) ),      refaddr( $data ),   'depth zero shares root' );
is( refaddr( Module::Generic::Clone::copy( $data, 1 )->{a} ), refaddr( $shared ), 'depth one shares child' );
my $cycle;
$cycle = \$cycle;
my $cc = Module::Generic::Clone::copy( $cycle );
is( refaddr( $$cc ), refaddr( $cc ), 'scalar cycle copied' );
undef( $$cc );
undef( $cycle );
my $sparse = [];
$sparse->[4] = undef;
$copy = Module::Generic::Clone::copy( $sparse );
ok( !exists( $copy->[0] ) && exists( $copy->[4] ), 'sparse array preserved' );
my $blessed = bless( { a => [] } => 'My::Object' );
$copy = Module::Generic::Clone::copy( $blessed );
is( blessed( $copy ), 'My::Object', 'blessing preserved' );
isnt( refaddr( $copy->{a} ), refaddr( $blessed->{a} ), 'blessed object attributes copied' );
tie( my %h, 'Tie::StdHash' );
tie( my @a, 'Tie::StdArray' );
$h{a} = 1;
@a = ( 2, 3 );
my $deep = { hash => \%h, array => \@a };
$deep = { next => $deep } for( 1..5000 );
$copy = Module::Generic::Clone::copy( $deep );
$copy = $copy->{next} for( 1..5000 );
ok( tied( %{$copy->{hash}} ),  'deep hash tie preserved' );
ok( tied( @{$copy->{array}} ), 'deep array tie preserved' );
isnt( refaddr( tied( %{$copy->{hash}} ) ), refaddr( tied( %h ) ), 'tie object independently copied' );
$copy->{hash}->{a} = 4;
is( $h{a}, 1, 'source tie unaffected' );
SKIP:
{
    eval{ require HTTP::XSHeaders; 1 } || skip( 'HTTP::XSHeaders is not installed', 10 );
    {
        package
            My::FallbackHeaders;  # Hide from CPAN
        our @ISA = qw( HTTP::XSHeaders );
        sub _deep_clone_native { return( shift->SUPER::clone( @_ ) ); }
    }
    my $header = My::FallbackHeaders->new( A => 1 );
    my $graph = { headers => $header, shared => [] };
    $header->{shared} = $graph->{shared};
    $header->{root}   = $graph;
    weaken( $header->{root} );
    my $new = Module::Generic::Clone::copy( $graph );
    is( blessed( $new->{headers} ), 'My::FallbackHeaders', 'native class preserved' );
    is( $new->{headers}->header( 'A' ), 1, 'native state preserved' );
    is( refaddr( $new->{headers}->{shared} ), refaddr( $new->{shared} ), 'native attribute alias preserved' );
    is( refaddr( $new->{headers}->{root} ),   refaddr( $new ),           'native weak back reference preserved' );
    ok( isweak( $new->{headers}->{root} ),                               'native back reference stays weak' );
    $new->{headers}->header( A => 2 );
    is( $header->header( 'A' ), 1, 'source native list unaffected' );
    {
        package
            My::FallbackBadHeaders;  # Hide from CPAN
        our @ISA = qw( HTTP::XSHeaders );
        sub clone { return( bless( {} => ref( $_[0] ) ) ); }
    }
    my $bad = My::FallbackBadHeaders->new( A => 1 );
    {
        package
            My::FallbackWitness;  # Hide from CPAN
        our $destroyed = 0;
        sub DESTROY { $destroyed++; }
    }
    my $witness = bless( {} => 'My::FallbackWitness' );
    $witness->{self} = $witness;
    my $before = $My::FallbackWitness::destroyed;
    local $@;
    eval{ Module::Generic::Clone::copy( [ $witness, $bad ] ) };
    like( $@, qr/did not preserve external magic/,        'missing native state rejected' );
    is( $My::FallbackWitness::destroyed, $before + 1,     'partial cycle released on exception' );
    is( refaddr( $witness->{self} ), refaddr( $witness ), 'original cycle unchanged' );
    is( $bad->header( 'A' ), 1, 'original native list still usable' );
    delete( $witness->{self} );
}

done_testing();

__END__

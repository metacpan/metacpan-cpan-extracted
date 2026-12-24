package main;

use 5.008;

use strict;
use warnings;

BEGIN {
    delete $ENV{TZ};
}

use Astro::App::Satpass2;
use Test2::V0;

use constant ASTRO_SPACETRACK_PRESENT => do {
    local $@ = undef;
    eval {
	require Astro::SpaceTrack;
	1;
    } || 0;
};
use constant ASTRO_SPACETRACK_COMPLETION => do {
    local $@ = undef;
    eval {
	require Astro::SpaceTrack;
	Astro::SpaceTrack->VERSION( 0.185 );
	1;
    } || 0;
};

my $app = Astro::App::Satpass2->new();

complete( '', get_builtins( 0 ) );

complete( 'core.', get_builtins( 1 ) );

$app->macro( define => hi => 'echo hello world' );
$app->macro( define => bye => 'echo goodbye cruel world' );
$app->macro( define => '--completion', 'mercury venus mars', planet =>
    'echo "\\L\\u$1"' );

complete( '', get_builtins( 0, qw{ bye hi planet } ),
    q<Complete '' after defining macros> );

complete( 'a', [ qw{ alias almanac } ] );

complete( 'core.a', [ qw{ core.alias core.almanac } ] );

complete( 'al', [ qw{ alias almanac } ] );

complete( 'alm', [ qw{ almanac } ] );

complete( 'z', [] );

complete( 'almanac -h', [ qw{ -horizon } ] );

complete( 'almanac --h', [ qw{ --horizon } ] );

complete( 'formatter ', [ qw{
	date_format
	desired_equinox_dynamical
	gmt
	local_coord
	template
	time_format
	tz
	} ] );

complete( 'formatter d', [ qw{
	date_format
	desired_equinox_dynamical
	} ] );

complete( 'formatter te', [ qw{
	template
	} ] );

complete( 'formatter template -', [ qw{
	-changes
	-raw
	} ] );

complete( 'formatter template lo', [ qw{
	location
	} ] );

complete( 'macro ', [ qw{ brief define delete list load } ] );

complete( 'core.macro ', [ qw{ brief define delete list load } ] );

complete( 'macro l', [ qw{ list load } ] );

complete( 'core.macro l', [ qw{ list load } ] );

complete( 'macro lo', [ qw{ load } ] );

complete( 'core.macro lo', [ qw{ load } ] );

complete( 'macro load -', [ qw{ -lib -verbose } ] );

complete( 'core.macro load -', [ qw{ -lib -verbose } ] );

complete( 'macro load --', [ qw{ --lib --verbose } ] );

complete( 'core.macro load --', [ qw{ --lib --verbose } ] );

complete( 'macro list ', [ qw{ bye hi planet } ] );

complete( 'macro list h', [ qw{ hi } ] );

complete( 'macro list z', [] );

complete( 'planet ', [ qw{ mars mercury venus } ] );

complete( 'planet m', [ qw{ mars mercury } ] );

complete( 'planet v', [ qw{ venus } ] );

{
    my $c = ASTRO_SPACETRACK_PRESENT ? sub { [ @_ ] } : sub { [] };

    complete( 'sp', $c->( qw{ spacetrack } ) );

    $c = ASTRO_SPACETRACK_COMPLETION ? sub { [ @_ ] } : sub { [] };

    complete( 'spacetrack ce', $c->( qw{ celestrak
	    celestrak_supplemental } ) );

    complete( 'spacetrack celestrak a', $c->( qw{ active amateur analyst
	    argos ast } ) );
}

complete( 'show i', [ qw{ illum initfile } ] );

complete( 'sky ', [ qw{ add class clear drop list load lookup tle } ] );

complete( 'sky l', [ qw{ list load lookup } ] );

complete( 'sky lo', [ qw{ load lookup } ] );

complete( 'sky loa', [ qw{ load } ] );

complete( 'sky class -', [ qw{ -add -delete } ] );

complete( 'sky class --', [ qw{ --add --delete } ] );

done_testing;

sub complete {
    my ( $line, $want, $name ) = @_;

    my $start = length $line;
    my $text;
    if ( $line =~ m/ ( \S+ ) \z /smx ) {
	$start -= length $1;
	$text = ( split qr< \s+ >smx, $line )[-1];
    } else {
	$text = '';
    }

    my @rslt = $app->__readline_completer( $text, $line, $start );

    @_ = ( \@rslt, $want, $name || "Complete '$line'" );
    goto &is;
}

{
    my @core;

    # If $add_core is true, you get 'core.' prefixed to the names of all
    # built-ins. If it is false, there is no prefix, but 'core.' is
    # added to the returned data.
    sub get_builtins {
	my ( $add_core, @extra ) = @_;
	unless ( @core ) {
	    foreach ( keys %Astro::App::Satpass2:: ) {
		m/ \A _ /smx
		    and next;
		my $code = Astro::App::Satpass2->can( $_ )
		    or next;
		Astro::App::Satpass2->__get_attr( $code, 'Verb' )
		    or next;
		Astro::App::Satpass2->__have_required_modules_for_command( $code )
		    or next;
		push @core, $_;
	    }
	}
	my @rslt = $add_core ?
	    sort map { "core.$_" } @core, @extra :
	    sort @core, 'core.', @extra;
	return \@rslt;
    }
}

1;

# ex: set textwidth=72 :

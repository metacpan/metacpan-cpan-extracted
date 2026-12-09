use strict;
use warnings;

use Test::More;
use Scalar::Util qw(refaddr);
use DBI;

use Developer::Dashboard::GoRoutine ();

# The transport codec contract. The channel transport walks the
# value graph in GoRoutine.pm and hands the walked graph to a
# serialiser; that serialiser is being replaced by a module-owned
# codec, pure Perl with no C state, because the old serialiser's
# inherited state inside cloned workers was convicted by the
# ladder2 run. These pins define the codec's contract at its own
# level, at the ruled entry points
# Developer::Dashboard::GoRoutine::_transport_freeze and
# _transport_thaw: a reference in, bytes out; bytes in, a
# reference out.
#
# The codec carries a CLOSED shape set: undef, plain scalars,
# array references, hash references, scalar references, and
# blessed references with their class, including nested shapes.
# Identity is part of the contract: a reference shared in two
# places arrives as one shared reference, and a cycle survives.
# A shape outside the set - a coderef, a glob or handle, a
# database handle - is refused at freeze with an error naming
# the shape, never guessed at. The special handling those shapes
# receive at channel level (coderef snapshots, live handles,
# database proxies) lives in the walker above the codec, which
# replaces them with markers before the codec sees the graph;
# these pins judge the codec only, and do not restate t/1019's
# channel-level contract.
#
# Every call is eval-guarded so a codec that cannot carry a
# shape yet fails as assertions, never as a killed file.

package CodecPin::HashObj;
sub new { my ( $class, %kv ) = @_; return bless \%kv, $class; }

package CodecPin::ArrayObj;
sub new { my ( $class, @v ) = @_; return bless \@v, $class; }

package CodecPin::ScalarObj;
sub new { my ( $class, $v ) = @_; return bless \$v, $class; }

package main;

sub _freeze {
    my ($value) = @_;
    my $fn = Developer::Dashboard::GoRoutine->can('_transport_freeze');
    return ( undef, '_transport_freeze is not defined' ) if !$fn;
    my $bytes = eval { $fn->( \$value ) };
    return ( undef, $@ ) if $@;
    return ( $bytes, undef );
}

sub _thaw {
    my ($bytes) = @_;
    my $fn = Developer::Dashboard::GoRoutine->can('_transport_thaw');
    return ( undef, '_transport_thaw is not defined' ) if !$fn;
    my $ref = eval { $fn->($bytes) };
    return ( undef, $@ ) if $@;
    return ( $ref, undef );
}

sub _roundtrip {
    my ($value) = @_;
    my ( $bytes, $ferr ) = _freeze($value);
    return ( undef, $ferr ) if defined $ferr;
    my ( $ref, $terr ) = _thaw($bytes);
    return ( undef, $terr ) if defined $terr;
    return ( $$ref, undef );
}

# The surface.
ok( Developer::Dashboard::GoRoutine->can('_transport_freeze'),
    'the codec surface: _transport_freeze is defined' );
ok( Developer::Dashboard::GoRoutine->can('_transport_thaw'),
    'the codec surface: _transport_thaw is defined' );

{
    my ( $bytes, $err ) = _freeze( { a => 1 } );
    ok( defined $bytes && !ref $bytes, 'freeze returns bytes' );
    my ( $ref, $terr ) = _thaw( defined $bytes ? $bytes : '' );
    ok( ref $ref, 'thaw returns a reference' );
}

# Plain shapes.
{
    my ( $out, $err ) = _roundtrip(undef);
    ok( !defined $err && !defined $out, 'undef round-trips as undef' );
}
{
    my ( $out, $err ) = _roundtrip('a plain string');
    is( $out, 'a plain string', 'a plain string round-trips' );
}
{
    my ( $out, $err ) = _roundtrip(42);
    ok( defined $out && $out == 42 && $out eq '42',
        'a plain number round-trips in numeric and string use' );
}
{
    my ( $out, $err ) = _roundtrip(3.5);
    ok( defined $out && $out == 3.5, 'a plain float round-trips' );
}
{
    my ( $out, $err ) = _roundtrip('');
    ok( defined $out && $out eq '', 'an empty string round-trips as defined' );
}
{
    my ( $out, $err ) = _roundtrip( [ 1, 'two', undef, 4.5 ] );
    is_deeply( $out, [ 1, 'two', undef, 4.5 ], 'an array reference round-trips' );
}
{
    my ( $out, $err ) = _roundtrip( { a => 1, b => 'two', c => undef } );
    is_deeply( $out, { a => 1, b => 'two', c => undef },
        'a hash reference round-trips' );
}
{
    my $scalar = 'referenced';
    my ( $out, $err ) = _roundtrip( \$scalar );
    ok( ref $out eq 'SCALAR' && ${$out} eq 'referenced',
        'a scalar reference round-trips to an equal referent' );
}
{
    my $num = 7;
    my ( $out, $err ) = _roundtrip( \$num );
    ok( ref $out eq 'SCALAR' && ${$out} == 7,
        'a scalar reference to a number round-trips' );
}

# Nested shapes.
{
    my $value = {
        list => [ 1, [ 2, 3 ], { deep => 'yes' } ],
        ref  => \'leaf',
        none => undef,
    };
    my ( $out, $err ) = _roundtrip($value);
    is_deeply( $out, $value, 'nested containers round-trip at depth' );
}

# Blessed shapes keep their class.
{
    my $obj = CodecPin::HashObj->new( x => 1, y => [ 2, 3 ] );
    my ( $out, $err ) = _roundtrip($obj);
    ok( ref $out eq 'CodecPin::HashObj', 'a blessed hash keeps its class' );
    is_deeply(
        ref $out eq 'CodecPin::HashObj' ? { %$out } : undef,
        { x => 1, y => [ 2, 3 ] },
        'a blessed hash keeps its contents' );
}
{
    my $obj = CodecPin::ArrayObj->new( 'a', 'b' );
    my ( $out, $err ) = _roundtrip($obj);
    ok( ref $out eq 'CodecPin::ArrayObj', 'a blessed array keeps its class' );
    is_deeply(
        ref $out eq 'CodecPin::ArrayObj' ? [@$out] : undef,
        [ 'a', 'b' ],
        'a blessed array keeps its contents' );
}
{
    my $obj = CodecPin::ScalarObj->new('inner');
    my ( $out, $err ) = _roundtrip($obj);
    ok( ref $out eq 'CodecPin::ScalarObj' && ${$out} eq 'inner',
        'a blessed scalar reference keeps its class and referent' );
}
{
    my $value = {
        plain => [ 1, 2 ],
        obj   => CodecPin::HashObj->new( inner => \'deep' ),
    };
    my ( $out, $err ) = _roundtrip($value);
    ok( ref $out eq 'HASH'
          && ref $out->{obj} eq 'CodecPin::HashObj'
          && ref $out->{obj}{inner} eq 'SCALAR'
          && ${ $out->{obj}{inner} } eq 'deep',
        'a blessed shape nested in plain containers keeps class and depth' );
}

# Identity: shared references and cycles.
{
    my $shared = [ 1, 2 ];
    my ( $out, $err ) = _roundtrip( [ $shared, $shared ] );
    ok( ref $out eq 'ARRAY'
          && refaddr( $out->[0] ) == refaddr( $out->[1] ),
        'a reference shared in two places arrives as one shared reference' );
}
{
    my $cyclic = { name => 'loop' };
    $cyclic->{self} = $cyclic;
    my ( $out, $err ) = _roundtrip($cyclic);
    ok( ref $out eq 'HASH'
          && ( $out->{name} // '' ) eq 'loop'
          && ref $out->{self}
          && refaddr( $out->{self} ) == refaddr($out),
        'a self-referential cycle survives the round trip' );
}
{
    my $a = { name => 'a' };
    my $b = { name => 'b', to_a => $a };
    $a->{to_b} = $b;
    my ( $out, $err ) = _roundtrip($a);
    ok( ref $out eq 'HASH'
          && ref $out->{to_b} eq 'HASH'
          && ref $out->{to_b}{to_a}
          && refaddr( $out->{to_b}{to_a} ) == refaddr($out),
        'a two-node cycle survives the round trip' );
}

# Outside the set: refused at freeze, by name.
{
    my ( $bytes, $err ) = _freeze( sub { 1 } );
    ok( !defined $bytes && defined $err && $err =~ /CODE/,
        'a coderef is refused at freeze with an error naming CODE' );
}
{
    open my $fh, '<', $0 or die "open $0: $!";
    my ( $bytes, $err ) = _freeze($fh);
    close $fh;
    ok( !defined $bytes && defined $err && $err =~ /GLOB|handle|IO/i,
        'a handle is refused at freeze with an error naming the shape' );
}
{
    my $dbh = DBI->connect( 'dbi:Mem:', '', '', { RaiseError => 0 } );
    SKIP: {
        skip 'no in-memory DBI handle available', 1 if !$dbh;
        my ( $bytes, $err ) = _freeze($dbh);
        ok( !defined $bytes && defined $err && $err =~ /DBI|database/i,
            'a database handle is refused at freeze with an error naming it' );
    }
    $dbh->disconnect if $dbh;
}

done_testing();

__END__

=head1 NAME

t/1022-goroutine-transport-codec.t - the transport codec carries its closed shape set

=head1 PURPOSE

Pins the contract of the module-owned transport codec at its
ruled entry points, _transport_freeze and _transport_thaw in
Developer::Dashboard::GoRoutine: the closed shape set it must
carry (undef, plain scalars, array, hash and scalar
references, blessed references with their class, nested
shapes), the identity it must preserve (shared references and
cycles), and the shapes it must refuse by name (coderefs,
handles, database handles).

=head1 WHY IT EXISTS

The channel transport's serialiser is being replaced because
the old serialiser's inherited C state inside cloned workers
was convicted by the ladder2 run. The replacement changes the
serialiser's state, not the transport's semantics; these pins
hold the semantics so the swap cannot change them silently.

=head1 WHEN TO USE

Run whenever the transport codec or the value shapes the
channels carry change.

=head1 HOW TO USE

    prove -v t/1022-goroutine-transport-codec.t

=head1 WHAT USES IT

Nothing calls this file directly. It guards the codec beneath
the channel transport whose channel-level type contract is
pinned by t/1019.

=head1 EXAMPLES

A refused shape reports as: not ok - a coderef is refused at
freeze with an error naming CODE.

=head1 EXPECTED STATE

Every shape in the closed set round-trips with its class and
identity intact, and every shape outside it dies at freeze
with a named error.

=cut

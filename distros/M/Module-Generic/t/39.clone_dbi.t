#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Module::Generic - t/clone_dbi.t
## Tests for DBI resource handling by both deep cloning engines
##----------------------------------------------------------------------------
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    use Scalar::Util qw( refaddr isweak weaken );
    use Test::More;
    local $@;
    eval{ require DBI; 1 } || plan( skip_all => 'DBI is not installed' );
    eval{ require DBD::ExampleP; 1 } || plan( skip_all => 'DBD::ExampleP is not installed' );
};

use strict;
use warnings;

BEGIN
{
    require_ok( 'Module::Generic' )        or BAIL_OUT( "Cannot load Module::Generic" );
    require_ok( 'Module::Generic::Clone' ) or BAIL_OUT( "Cannot load Module::Generic::Clone" );
};

my $dbh = DBI->connect( 'dbi:ExampleP:', '', '', { RaiseError => 1, PrintError => 0 } );
my $sth = $dbh->prepare( 'select name from .' );
my $inner = tied( %$dbh );
my $data =
{
    db      => $dbh,
    again   => $dbh,
    st      => $sth,
    inner   => $inner,
    values  => [ $dbh ],
    weak    => $dbh
};
weaken( $data->{weak} );
my @engines = ( [ 'Pure Perl' => sub{ Module::Generic::Clone::copy( @_ ) } ] );
push( @engines, [ XS => sub{ Module::Generic->_deep_clone( @_ ) } ] ) if( $Module::Generic::XS_LOADED );

foreach my $engine ( @engines )
{
    my( $name, $copy ) = @$engine;
    subtest $name => sub
    {
        my $new = $copy->( $data );
        isnt( refaddr( $new ), refaddr( $data ), 'ordinary root copied' );
        is( refaddr( $new->{db} ), refaddr( $dbh ), 'database handle shared' );
        is( refaddr( $new->{again} ), refaddr( $dbh ), 'database alias preserved' );
        is( refaddr( $new->{st} ), refaddr( $sth ), 'statement handle shared' );
        is( refaddr( $new->{inner} ), refaddr( $inner ), 'native inner handle shared' );
        is( refaddr( $new->{values}->[0] ), refaddr( $dbh ), 'array value shared' );
        isnt( refaddr( $new->{values} ), refaddr( $data->{values} ), 'array container copied' );
        ok( isweak( $new->{weak} ), 'weak reference preserved' );
        is( refaddr( $new->{weak} ), refaddr( $dbh ), 'weak reference points to original handle' );
        is( refaddr( $copy->( $dbh ) ), refaddr( $dbh ), 'direct database handle shared' );
        is( refaddr( $copy->( $sth ) ), refaddr( $sth ), 'direct statement handle shared' );
        $new->{db} = undef;
        is( refaddr( $data->{db} ), refaddr( $dbh ), 'reference slot remains independent' );
        undef( $new );
        ok( $dbh->ping, 'database handle still usable after the copy is released' );
        ok( defined( $sth->execute ), 'statement handle still usable' );
        $sth->finish;

        my $deep =
        {
            db   => $dbh,
            st   => $sth,
            weak => $dbh
        };
        weaken( $deep->{weak} );
        $deep = { next => $deep } for( 1..5000 );
        my $deep_copy = $copy->( $deep );
        my $leaf = $deep_copy;
        $leaf = $leaf->{next} for( 1..5000 );
        is( refaddr( $leaf->{db} ), refaddr( $dbh ), 'deep database handle shared' );
        is( refaddr( $leaf->{st} ), refaddr( $sth ), 'deep statement handle shared' );
        ok( isweak( $leaf->{weak} ), 'deep weak reference preserved' );
        is( refaddr( $leaf->{weak} ), refaddr( $dbh ), 'deep weak reference points to the handle' );
        my $chain = $dbh;
        for( 1..5000 )
        {
            my $link = $chain;
            $chain   = \$link;
        }
        my $chain_copy = $copy->( $chain );
        $chain_copy = $$chain_copy for( 1..5000 );
        is( refaddr( $chain_copy ), refaddr( $dbh ), 'handle at the end of a deep reference chain shared' );
        my $cycle = { db => $dbh };
        $cycle->{self} = $cycle;
        my $cycle_copy = $copy->( $cycle );
        is( refaddr( $cycle_copy->{self} ), refaddr( $cycle_copy ), 'cycle in the containing graph preserved' );
        is( refaddr( $cycle_copy->{db} ), refaddr( $dbh ), 'handle in the cycle shared' );
        delete( $cycle->{self} );
        delete( $cycle_copy->{self} );
        # An object merely blessed into a DBI class is not a live handle.
        # Use a subclass with a harmless destructor for this synthetic object.
        {
            package
                My::PlainDBI;  # Hide from CPAN
            our @ISA = qw( DBI::db );
            sub DESTROY {}
        }
        my $plain = bless( { a => [] }, 'My::PlainDBI' );
        my $plain_copy = $copy->( $plain );
        isnt( refaddr( $plain_copy ), refaddr( $plain ), 'ordinary hash in a DBI subclass is not shared' );
        isnt( refaddr( $plain_copy->{a} ), refaddr( $plain->{a} ), 'ordinary nested value copied' );
        ok( $dbh->ping, 'original handle remains live' );
        # done_testing();
    };
}

$sth->finish;
$dbh->disconnect;
done_testing();

__END__

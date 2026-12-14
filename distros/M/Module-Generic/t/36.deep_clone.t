#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Module::Generic - t/deep_clone.t
## Tests for the _deep_clone helper method in Module::Generic
##----------------------------------------------------------------------------
BEGIN
{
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
    plan( skip_all => 'Module::Generic XS component is not loaded' ) unless( $Module::Generic::XS_LOADED );
};

my $o = bless( {} => 'Module::Generic' );

# NOTE: plain structures
subtest 'Plain structures' => sub
{
    my $data = { a => 1, b => [ 1, 2, { c => 'd' } ], e => \'scalar', f => undef, g => "\x{5929}\x{72d7}" };
    my $copy = $o->_deep_clone( $data );
    is_deeply( $copy, $data, 'same content' );
    isnt( refaddr( $copy ), refaddr( $data ), 'top level copied' );
    isnt( refaddr( $copy->{b} ), refaddr( $data->{b} ), 'nested array copied' );
    isnt( refaddr( $copy->{b}->[2] ), refaddr( $data->{b}->[2] ), 'nested hash copied' );
    $copy->{b}->[2]->{c} = 'changed';
    is( $data->{b}->[2]->{c}, 'd', 'original unaffected by a change in the copy' );
    ok( utf8::is_utf8( $copy->{g} ), 'UTF-8 flag preserved' );
    is( $o->_deep_clone( 'plain' ), 'plain', 'non-reference value' );
    ok( !defined( $o->_deep_clone( undef ) ), 'undef value' );
};

# NOTE: Circular and shared references
subtest 'Circular and shared references' => sub
{
    my $data = { name => 'root' };
    $data->{self} = $data;
    my $shared = [ 1, 2 ];
    $data->{x} = $shared;
    $data->{y} = $shared;
    my $copy = $o->_deep_clone( $data );
    is( refaddr( $copy->{self} ), refaddr( $copy ), 'cycle points to the copy' );
    is( refaddr( $copy->{x} ), refaddr( $copy->{y} ), 'shared reference stays shared in the copy' );
    isnt( refaddr( $copy->{x} ), refaddr( $shared ), 'shared reference copied' );
    delete( $data->{self} );
    delete( $copy->{self} );
};

# NOTE: Weak references
subtest 'Weak references' => sub
{
    my $parent = { name => 'parent' };
    my $child  = { parent => $parent };
    weaken( $child->{parent} );
    $parent->{child} = $child;
    my $copy = $o->_deep_clone( $parent );
    ok( isweak( $copy->{child}->{parent} ), 'weak reference stays weak' );
    is( refaddr( $copy->{child}->{parent} ), refaddr( $copy ), 'weak reference points to the copy' );
};

# NOTE: Blessed objects
subtest 'Blessed objects' => sub
{
    my $obj = bless( { list => [ 1, 2, 3 ] } => 'My::Object' );
    my $copy = $o->_deep_clone( $obj );
    is( blessed( $copy ), 'My::Object', 'blessing preserved' );
    isnt( refaddr( $copy ), refaddr( $obj ), 'object copied' );
    is_deeply( $copy->{list}, [ 1, 2, 3 ], 'content preserved' );
};

# NOTE: Depth
subtest 'Depth' => sub
{
    my $data = { a => { b => { c => 1 } } };
    my $same = $o->_deep_clone( $data, 0 );
    is( refaddr( $same ), refaddr( $data ), 'depth 0 returns the value itself' );
    my $one = $o->_deep_clone( $data, 1 );
    isnt( refaddr( $one ), refaddr( $data ), 'depth 1 copies the top level' );
    is( refaddr( $one->{a} ), refaddr( $data->{a} ), 'depth 1 shares the second level' );
};

# NOTE: Tied hash
subtest 'Tied hash' => sub
{
    require Tie::Hash;
    tie( my %h, 'Tie::StdHash' );
    %h = ( a => 1, b => 2 );
    my $copy = $o->_deep_clone( \%h );
    ok( tied( %$copy ), 'copy is tied' );
    isnt( refaddr( tied( %$copy ) ), refaddr( tied( %h ) ), 'tie object copied' );
    is_deeply( { %$copy }, { a => 1, b => 2 }, 'content preserved' );
};

# NOTE: Deep nesting (iterative path)
subtest 'Deep nesting (iterative path)' => sub
{
    my $deep = my $leaf = {};
    $deep = { next => $deep, list => [ $deep ] } for( 1..5000 );
    my $copy = $o->_deep_clone( $deep );
    my $n = 0;
    my $p = $copy;
    while( $p->{next} ) { $p = $p->{next}; $n++; }
    is( $n, 5000, 'all levels copied' );
    isnt( refaddr( $p ), refaddr( $leaf ), 'deepest leaf copied' );
    my $chain = \'leaf';
    for( 1..5000 ) { my $link = $chain; $chain = \$link; }
    my $copy2 = $o->_deep_clone( $chain );
    my $depth = 0;
    my $q = $copy2;
    while( ref( $q ) eq 'REF' ) { $q = $$q; $depth++; }
    is( $depth, 5000, 'deep scalar reference chain copied' );
    is( $$q, 'leaf', 'leaf of the reference chain copied' );
    my $cycle;
    $cycle = \$cycle;
    my $copy3 = $o->_deep_clone( $cycle );
    is( refaddr( $$copy3 ), refaddr( $copy3 ), 'self-referencing scalar reference cloned as a cycle' );
    undef( $$copy3 );
    undef( $cycle );
};

# NOTE: A finite depth must still be honoured after switching to the work queue.
subtest 'Iterative depth and tied containers' => sub
{
    my $deep = {};
    $deep = { next => $deep } for( 1..5000 );
    my $copy = $o->_deep_clone( $deep, 2500 );
    my( $src, $dst ) = ( $deep, $copy );
    for( 1..2499 ) { $src = $src->{next}; $dst = $dst->{next}; }
    isnt( refaddr( $src ), refaddr( $dst ), 'last cloned level is independent' );
    is( refaddr( $src->{next} ), refaddr( $dst->{next} ), 'depth boundary shares the source' );
    require Tie::Hash;
    require Tie::Array;
    tie( my %h, 'Tie::StdHash' );
    tie( my @a, 'Tie::StdArray' );
    $h{a} = 1;
    @a = ( 2, 3 );
    $deep = { hash => \%h, array => \@a };
    $deep = { next => $deep } for( 1..5000 );
    $copy = $o->_deep_clone( $deep );
    $dst = $copy;
    $dst = $dst->{next} for( 1..5000 );
    ok( tied( %{$dst->{hash}} ), 'deep hash is tied' );
    ok( tied( @{$dst->{array}} ), 'deep array is tied' );
    isnt( refaddr( tied( %{$dst->{hash}} ) ), refaddr( tied( %h ) ), 'deep hash tie object copied' );
    isnt( refaddr( tied( @{$dst->{array}} ) ), refaddr( tied( @a ) ), 'deep array tie object copied' );
    $dst->{hash}->{a} = 4;
    $dst->{array}->[0] = 5;
    is( $h{a}, 1, 'source tied hash unaffected' );
    is( $a[0], 2, 'source tied array unaffected' );
};

SKIP:
{
    # The reason why the integration of _deep_clone in my XS started: Clone::clone() did
    # not handle well cloning of HTTP::XSHeaders objects used in HTTP::Promise.
    # Here is what it was doing:
    # 1. Clone copies the mg_ptr as-is with sv_magicext(..., mg->mg_ptr, ...).
    # 2. The original and the clone then point to the same HList.
    # 3. Message::clone calls SUPER::clone (i.e. Clone::clone), then immediately replaces
    #    the copied headers with $self->headers->clone.
    # 4. The discarded copy goes through THX_mg_free and frees the shared HList.
    # 5. The original then operates on freed memory: this leads to corrupted results,
    #    followed by BUS/SEGV, then a double free.
    eval{ require HTTP::XSHeaders; 1 } || skip( 'HTTP::XSHeaders is not installed', 1 );
    # NOTE: Objects holding opaque XS state
    subtest 'Objects holding opaque XS state' => sub
    {
        my $h = HTTP::XSHeaders->new( 'Content-Type' => 'text/plain', A => 1 );
        my $data = { headers => $h, again => $h, list => [ $h ] };
        {
            my $copy = $o->_deep_clone( $data );
            isa_ok( $copy->{headers}, 'HTTP::XSHeaders' );
            isnt( refaddr( $copy->{headers} ), refaddr( $h ), 'headers object copied' );
            is( refaddr( $copy->{again} ), refaddr( $copy->{headers} ), 'aliases preserved' );
            is( refaddr( $copy->{list}->[0] ), refaddr( $copy->{headers} ), 'aliases preserved in arrays' );
            is( $copy->{headers}->header( 'A' ), 1, 'header value copied' );
            $copy->{headers}->header( A => 2 );
            is( $h->header( 'A' ), 1, 'original unaffected by a change in the copy' );
        }
        # The copy is freed at this point: the original must still be intact.
        is( $h->as_string, "Content-Type: text/plain\nA: 1\n", 'original intact after the copy is freed' );

        # Past the recursion limit, the iterative cloner must delegate too.
        my $deep = { headers => $h };
        $deep = { next => $deep } for( 1..5000 );
        my $chain = \$h;
        for( 1..5000 ) { my $link = $chain; $chain = \$link; }
        {
            my $copy = $o->_deep_clone( [ $deep, $chain ] );
            my $p = $copy->[0];
            $p = $p->{next} while( $p->{next} );
            isa_ok( $p->{headers}, 'HTTP::XSHeaders', 'deeply nested headers' );
            isnt( refaddr( $p->{headers} ), refaddr( $h ), 'deeply nested headers copied' );
            my $q = $copy->[1];
            $q = $$q while( ref( $q ) eq 'REF' );
            isa_ok( $q, 'HTTP::XSHeaders', 'headers at the end of a deep reference chain' );
            isnt( refaddr( $q ), refaddr( $h ), 'headers at the end of a deep reference chain copied' );
            is( refaddr( $q ), refaddr( $p->{headers} ), 'same headers object cloned only once' );
        }
        is( $h->header( 'A' ), 1, 'original intact after the deep copy is freed' );

        my $direct = $o->_deep_clone( $h );
        isa_ok( $direct, 'HTTP::XSHeaders', 'direct clone' );

        {
            package My::RecursiveHeaders;
            our @ISA = qw( HTTP::XSHeaders );
            sub clone { return( Module::Generic->_deep_clone( $_[0] ) ); }
        }
        my $rec = My::RecursiveHeaders->new( A => 1 );
        local $@;
        eval{ $o->_deep_clone( $rec ) };
        like( $@, qr/recursive clone\(\) delegation/, 'recursive delegation detected' );

        {
            package My::BadHeaders;
            our @ISA = qw( HTTP::XSHeaders );
            sub clone { return( $_[0] ); }
        }
        my $bad = My::BadHeaders->new( A => 1 );
        eval{ $o->_deep_clone( $bad ) };
        like( $@, qr/returned the original object/, 'clone() returning the original is rejected' );

        {
            package My::NoClone;
            our @ISA = qw( HTTP::XSHeaders );
        }
        my $noclone = My::NoClone->new( A => 1 );
        {
            no warnings 'redefine';
            local *HTTP::XSHeaders::clone;
            undef( &HTTP::XSHeaders::clone ) if( defined( &HTTP::XSHeaders::clone ) );
            eval{ $o->_deep_clone( $noclone ) };
        }
        like( $@, qr/provides no clone\(\) method/, 'object without clone() method is rejected' );
        is( $noclone->header( 'A' ), 1, 'object still usable after a rejected clone' );

        {
            package
                My::WrongClassHeaders;  # Hide from CPAN
            our @ISA = qw( HTTP::XSHeaders );
            sub clone { return( HTTP::XSHeaders->new( A => 1 ) ); }
        }
        my $wrong = My::WrongClassHeaders->new( A => 1 );
        eval{ $o->_deep_clone( $wrong ) };
        like( $@, qr/different class/, 'different class rejected' );
        {
            package
                My::MissingStateHeaders;  # Hide from CPAN
            our @ISA = qw( HTTP::XSHeaders );
            sub clone { return( bless( {} => ref( $_[0] ) ) ); }
        }
        my $missing = My::MissingStateHeaders->new( A => 1 );
        eval{ $o->_deep_clone( $missing ) };
        like( $@, qr/expected XS state/, 'missing native state rejected' );
        is( $missing->header( 'A' ), 1, 'original native state intact' );
        {
            package
                My::NativeHeaders;  # Hide from CPAN
            our @ISA = qw( HTTP::XSHeaders );
            sub _deep_clone_native { return( shift->SUPER::clone( @_ ) ); }
            sub clone { return( Module::Generic->_deep_clone( $_[0] ) ); }
        }
        my $native = My::NativeHeaders->new( A => 1 );
        my $graph = { headers => $native, shared => [] };
        $native->{shared} = $graph->{shared};
        $native->{self} = $native;
        weaken( $native->{self} );
        $native->{root} = $graph;
        weaken( $native->{root} );
        my $native_copy = $o->_deep_clone( $graph );
        is( refaddr( $native_copy->{headers}->{shared} ), refaddr( $native_copy->{shared} ), 'alias crosses native object boundary' );
        is( refaddr( $native_copy->{headers}->{self} ), refaddr( $native_copy->{headers} ), 'native self reference points to copy' );
        ok( isweak( $native_copy->{headers}->{self} ), 'native self reference stays weak' );
        is( refaddr( $native_copy->{headers}->{root} ), refaddr( $native_copy ), 'native back reference points to copied root' );
        ok( isweak( $native_copy->{headers}->{root} ), 'native back reference stays weak' );
        $native_copy->{headers}->header( A => 2 );
        is( $native->header( 'A' ), 1, 'native list independently copied' );
        my $deep_native = $graph;
        $deep_native = { next => $deep_native } for( 1..5000 );
        my $deep_copy = $o->_deep_clone( $deep_native );
        $deep_copy = $deep_copy->{next} for( 1..5000 );
        is( refaddr( $deep_copy->{headers}->{shared} ), refaddr( $deep_copy->{shared} ), 'deep native alias preserved' );
        is( refaddr( $deep_copy->{headers}->{root} ), refaddr( $deep_copy ), 'deep native back reference preserved' );
        {
            package
                My::CloneWitness;  # Hide from CPAN
            our $destroyed = 0;
            sub DESTROY { $destroyed++; }
        }
        my $witness = bless( {} => 'My::CloneWitness' );
        $witness->{self} = $witness;
        my $before = $My::CloneWitness::destroyed;
        eval{ $o->_deep_clone( [ $witness, $missing ] ) };
        like( $@, qr/expected XS state/, 'failure after a partially cloned array' );
        is( $My::CloneWitness::destroyed, $before + 1, 'partially cloned cycle released after exception' );
        is( refaddr( $witness->{self} ), refaddr( $witness ), 'source cycle unaffected' );
        my $failing = [ $witness, $missing ];
        $failing = { next => $failing } for( 1..5000 );
        $before = $My::CloneWitness::destroyed;
        eval{ $o->_deep_clone( $failing ) };
        like( $@, qr/expected XS state/, 'failure in the iterative path' );
        is( $My::CloneWitness::destroyed, $before + 1, 'partially cloned deep cycle released' );
        is( refaddr( $witness->{self} ), refaddr( $witness ), 'source cycle intact after deep failure' );
        delete( $witness->{self} );
    };
};

done_testing();

__END__

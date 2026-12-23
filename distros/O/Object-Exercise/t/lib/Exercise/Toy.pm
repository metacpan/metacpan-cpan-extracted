########################################################################
# housekeeping
########################################################################

package Exercise::Toy   v0.1.0;
use v5.40;

########################################################################
# the object the tests exercise: each method is one behavior
########################################################################

sub new( $class )
{
    bless { calls => 0 }, $class
}

sub fine( $self )
{
    1
}

sub pair( $self )
{
    ( 1, 2 )
}

sub echo( $self, @argz )
{
    @argz
}

sub context( $self )
{
    wantarray
    ? 'list'
    : 'scalar'
}

sub boom( $self )
{
    die "boom!\n"
}

sub object_die( $self )
{
    die Exercise::Toy::Error->new( 'TOY_ERROR' )
}

sub false_die( $self )
{
    die Exercise::Toy::False->new
}

sub count( $self )
{
    ++$self->{ calls }
}

sub calls( $self )
{
    $self->{ calls }
}

########################################################################
# exception objects: one that stringifies to its code, one that is
# false in boolean context
########################################################################

package Exercise::Toy::Error    v0.1.0
{
    use overload
        q{""}       => sub( $self, @ignore ) { $self->{ code } }
      , fallback    => 1
    ;

    sub new( $class, $code )
    {
        bless { code => $code }, $class
    }
}

package Exercise::Toy::False    v0.1.0
{
    use overload
        q{bool}     => sub( $self, @ignore ) { 0 }
      , q{""}       => sub( $self, @ignore ) { 'FALSE_ERROR' }
      , fallback    => 1
    ;

    sub new( $class )
    {
        bless {}, $class
    }
}

1
__END__

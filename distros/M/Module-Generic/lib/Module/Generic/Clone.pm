##----------------------------------------------------------------------------
## Module Generic - ~/lib/Module/Generic/Clone.pm
## Version v0.1.1
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/12/14
## Modified 2026/12/16
## All rights reserved
##
## Pure Perl fallback for Module::Generic deep cloning
## 
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package Module::Generic::Clone;
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    warnings::register_categories( 'Module::Generic' );
    use B ();
    use Scalar::Util qw( blessed refaddr reftype isweak weaken );
    our( $VERSION ) = 'v0.1.1';
};

use strict;
use warnings;

our %DELEGATING;

# Internal fallback for installations without the Module::Generic XS component.
sub copy
{
    my( $value, $depth ) = @_;
    $depth = defined( $depth ) ? int( $depth ) : -1;
    my $ctx = { seen => {}, weak => [], links => [] };
    local $@;
    my $new;
    my $ok = eval{ $new = _copy( $value, $depth, $ctx ); 1 };
    unless( $ok )
    {
        my $err = $@;
        # Break ordinary reference cycles in the incomplete copy, not the source.
        foreach my $slot ( @{$ctx->{links}} )
        {
            $$slot = undef;
        }
        die( $err );
    }
    foreach my $slot ( @{$ctx->{weak}} )
    {
        weaken( $$slot ) if( ref( $$slot ) && !isweak( $$slot ) );
    }
    return( $new );
}

sub _copy
{
    no warnings 'recursion';
    my( $src, $depth, $ctx ) = @_;
    return( $src ) if( !ref( $src ) || $depth == 0 );
    my $id = refaddr( $src );
    return( $ctx->{seen}->{ $id } ) if( exists( $ctx->{seen}->{ $id } ) );
    my $type = reftype( $src );
    my $class = blessed( $src );
    return( $src ) if( defined( $class ) && $type eq 'HASH' && _is_dbi_handle( $src ) );
    die( 'Module::Generic: threads::shared tie objects require the XS cloning engine' ) if( defined( $class ) && $class eq 'threads::shared::tie' );
    if( defined( $class ) && _external_magic( $src ) )
    {
        die( "Module::Generic: recursive clone() delegation detected for an object of class $class" ) if( $DELEGATING{ $id } );
        my $native = $type eq 'HASH' && UNIVERSAL::can( $src, '_deep_clone_native' );
        die( "Module::Generic: cannot clone an object of class $class: its class provides no clone() method" ) unless( $native || UNIVERSAL::can( $src, 'clone' ) );
        local $DELEGATING{ $id } = 1;
        my $dst = $native ? $src->_deep_clone_native : $src->clone;
        die( "Module::Generic: ${class}::clone() did not return an object of the same class" ) unless( blessed( $dst ) && blessed( $dst ) eq $class );
        die( "Module::Generic: ${class}::clone() returned the original object instead of a copy" ) if( refaddr( $dst ) == $id );
        die( "Module::Generic: ${class}::clone() did not preserve external magic" ) unless( _external_magic( $dst ) );
        die( "Module::Generic: ${class}::_deep_clone_native() must return an empty hash object holding independent XS state" ) if( $native && ( reftype( $dst ) ne 'HASH' || keys( %$dst ) ) );
        $ctx->{seen}->{ $id } = $dst;
        _copy_hash( $src, $dst, $depth > 0 ? $depth - 1 : -1, $ctx ) if( $native );
        return( $dst );
    }
    return( $src ) if( $type =~ /^(?:CODE|GLOB|IO|REGEXP)$/ );
    my $dst;
    if( $type eq 'HASH' )
    {
        $dst = {};
    }
    elsif( $type eq 'ARRAY' )
    {
        $dst = [];
    }
    elsif( $type eq 'SCALAR' || $type eq 'REF' )
    {
        my $slot;
        $dst = \$slot;
    }
    else
    {
        die( "Module::Generic: unsupported reference type '$type' in pure Perl clone" );
    }
    bless( $dst, $class ) if( defined( $class ) );
    $ctx->{seen}->{ $id } = $dst;
    my $next = $depth > 0 ? $depth - 1 : -1;
    if( $type eq 'HASH' )
    {
        if( my $tie = tied( %$src ) )
        {
            tie( %$dst, 'Module::Generic::Clone::Tie', _copy( $tie, -1, $ctx ) );
        }
        else
        {
            _copy_hash( $src, $dst, $next, $ctx );
        }
    }
    elsif( $type eq 'ARRAY' )
    {
        if( my $tie = tied( @$src ) )
        {
            tie( @$dst, 'Module::Generic::Clone::Tie', _copy( $tie, -1, $ctx ) );
        }
        else
        {
            $#$dst = $#$src;
            for( my $i = 0; $i <= $#$src; $i++ )
            {
                next unless( exists( $src->[$i] ) );
                $dst->[$i] = _copy( $src->[$i], $next, $ctx );
                push( @{$ctx->{links}}, \$dst->[$i] ) if( ref( $dst->[$i] ) );
                push( @{$ctx->{weak}}, \$dst->[$i] ) if( isweak( $src->[$i] ) );
            }
        }
    }
    else
    {
        if( my $tie = tied( $$src ) )
        {
            tie( $$dst, 'Module::Generic::Clone::Tie', _copy( $tie, -1, $ctx ) );
        }
        else
        {
            $$dst = _copy( $$src, $depth, $ctx );
            push( @{$ctx->{links}}, $dst ) if( ref( $$dst ) );
            push( @{$ctx->{weak}}, $dst ) if( isweak( $$src ) );
        }
    }
    return( $dst );
}

sub _copy_hash
{
    no warnings 'recursion';
    my( $src, $dst, $depth, $ctx ) = @_;
    foreach my $key ( keys( %$src ) )
    {
        $dst->{ $key } = _copy( $src->{ $key }, $depth, $ctx );
        push( @{$ctx->{links}}, \$dst->{ $key } ) if( ref( $dst->{ $key } ) );
        push( @{$ctx->{weak}}, \$dst->{ $key } ) if( isweak( $src->{ $key } ) );
    }
}

# Inspect magic types only. B does not expose a safe native ownership contract.
sub _external_magic
{
    my $sv = B::svref_2object( $_[0] );
    return(0) unless( $sv->can( 'MAGIC' ) );
    my $mg = $sv->MAGIC;
    while( defined( $mg ) && ref( $mg ) eq 'B::MAGIC' )
    {
        return(1) if( $mg->TYPE eq '~' );
        $mg = $mg->MOREMAGIC;
    }
    return(0);
}

# DBI's outer handle is tied to its native inner handle. Neither is a
# value object, and cloning must not establish another database connection.
sub _is_dbi_handle
{
    my $src = shift( @_ );
    return(0) unless( UNIVERSAL::isa( $src, 'DBI::common' ) );
    return(1) if( _external_magic( $src ) );
    my $tie = tied( %$src );
    return( blessed( $tie ) && UNIVERSAL::isa( $tie, 'DBI::common' ) && _external_magic( $tie ) ? 1 : 0 );
}

package Module::Generic::Clone::Tie;

# Reattach an already cloned tie object without running its constructor again.
sub TIEARRAY { return( $_[1] ); }

sub TIEHASH { return( $_[1] ); }

sub TIESCALAR { return( $_[1] ); }

1;
# NOTE: POD
__END__

=head1 NAME

Module::Generic::Clone - Internal pure Perl deep cloning fallback

=head1 VERSION

    v0.1.1

=head1 DESCRIPTION

Used by C<Module::Generic::_deep_clone()> when its XS component is unavailable.

This module is internal and is not a replacement for the public C<clone()> API of L<Module::Generic>.

See L<Module::Generic/_deep_clone> for the supported types and limitations.

=head1 METHODS

=head2 copy

    my $copy = Module::Generic::Clone::copy( $value, $depth );

Returns the cloned value or dies if cloning cannot be performed. An omitted or negative depth means unlimited depth. A depth of zero returns the original value.

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2026 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated files under the same terms as Perl itself.

=cut

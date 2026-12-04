#!perl
use strict;
use warnings FATAL => 'all';

use re '/aa';

use 5.014;

=head1 NAME

t/main.t - which IO::* openers the policy reads as unchecked, and which it
leaves alone

=head1 DESCRIPTION

Tables of snippets that must be reported and a table that must not.

A reported call is a constructor of an IO::* class, or an C<open> method, whose
result nobody tests.  The edges are the ways of testing it, at once or in the
next statement, the ways of passing it on, and the calls that look the same and
are not openers.

=cut

use Test::More;
use Perl::Critic;

# Loaded so that a syntax error in it is a compile failure here rather than
# Perl::Critic reporting no such policy.  Named as a string below, which is
# what ProhibitUnusedImports cannot see.
use Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen ();    ## no critic (ProhibitUnusedImports)

# The anchored long name because -single-policy is a pattern.
my $POLICY = '^Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen$';

# -profile => q{} because Perl::Critic otherwise walks up from cwd looking for a
# .perlcriticrc, finds this dist's own, and runs every policy in it against
# these snippets.  A configured case passes its profile as a string instead.
my $critic_with = sub {
    my ($config) = @_;
    my $profile = defined $config ? \"[InputOutput::RequireCheckedIOOpen]\n$config\n" : q{};
    return Perl::Critic->new( -profile => $profile, '-single-policy' => $POLICY, -severity => 1 );
};
my $critic = $critic_with->();

my $check_table = sub {
    my ( $label, $with, %cases ) = @_;
    foreach my $case ( sort keys %cases ) {
        my ( $expected, $source ) = @{ $cases{$case} };
        is( scalar $with->critique( \$source ), $expected, "$label: $case" ) or diag $source;
    }
    return;
};

$check_table->(
    'an opener whose result is not checked',
    $critic,
    'a constructor, alone'                  => [ 1, q{IO::File->new( $path, 'r' );} ],
    'assigned, and never tested'            => [ 1, q{my $fh = IO::File->new( $path, 'r' ); print {$fh} 1;} ],
    'assigned, and tested a statement late' => [ 1, q{my $fh = IO::File->new( $path, 'r' ); my $x = 1; die unless $fh;} ],
    'assigned, and the next statement uses' => [ 1, q{my $fh = IO::File->new( $path, 'r' ); print {$fh} 1 if $fh->opened;} ],
    'IO::Dir'                               => [ 1, q{my $dh = IO::Dir->new($dir); my @files = $dh->read;} ],
    'IO::Socket::INET'                      => [ 1, q{my $sock = IO::Socket::INET->new( PeerAddr => $host ); go();} ],
    'new_tmpfile, which takes nothing'      => [ 1, q{my $fh = IO::File->new_tmpfile; go();} ],
    'an open method'                        => [ 1, q{my $fh = IO::File->new; $fh->open( $path, 'r' );} ],
    'fdopen'                                => [ 1, q{my $io = IO::Handle->new; $io->fdopen( 3, 'w' );} ],
    'stored in a hash, and never tested'    => [ 1, q{$h{fh} = IO::File->new( $path, 'r' ); go();} ],
    'in a hash constructor'                 => [ 1, q{my %h = ( fh => IO::File->new( $path, 'r' ) );} ],
    'in an anonymous hash'                  => [ 1, q{return { fh => IO::File->new( $path, 'r' ) };} ],
    'pushed onto an array'                  => [ 1, q{push @handles, IO::File->new( $path, 'r' );} ],
    'a method called on the result'         => [ 1, q{my $line = IO::File->new( $path, 'r' )->getline;} ],
    'the right of a default'                => [ 1, q{my $fh = $cached || IO::File->new( $path, 'r' );} ],
    'with a postfix if'                     => [ 1, q{IO::File->new( $path, 'w' ) if $want;} ],
    'last in the block of an if'            => [ 1, q{if ($want) { IO::File->new( $path, 'w' ) }} ],
    'a do block, assigned and not tested'   => [ 1, q{my $fh = do { IO::File->new( $path, 'r' ) }; go();} ],
    'a do block, dropped'                   => [ 1, q{do { IO::File->new( $path, 'r' ) };} ],
    'two in one file'                       => [ 2, q{IO::File->new( $a1, 'r' ); IO::Dir->new($d1);} ],
);

$check_table->(
    'checked at once',
    $critic,
    'or die'                        => [ 0, q{my $fh = IO::File->new( $path, 'r' ) or die "$path: $!";} ],
    '|| die'                        => [ 0, q{IO::File->new( $path, 'r' ) || die;} ],
    '// die'                        => [ 0, q{my $fh = IO::File->new( $path, 'r' ) // die "$path: $!";} ],
    'and'                           => [ 0, q{IO::File->new( $path, 'r' ) and go();} ],
    'a ternary'                     => [ 0, q{my $ok = IO::File->new( $path, 'r' ) ? 1 : 0;} ],
    'in the condition of an unless' => [ 0, q{unless ( my $fh = IO::File->new( $path, 'r' ) ) { die }} ],
    'in the condition of an if'     => [ 0, q{if ( my $fh = IO::File->new( $path, 'r' ) ) { go($fh) }} ],
    'in parentheses, then or die'   => [ 0, q{( my $fh = IO::File->new( $path, 'r' ) ) or die;} ],
    'the condition of a postfix if' => [ 0, q{go() if IO::File->new( $path, 'r' );} ],
    'a do block, or die'            => [ 0, q{my $fh = do { IO::File->new( $path, 'r' ) } or die;} ],
    'an eval block, or die'         => [ 0, q{my $fh = eval { IO::File->new( $path, 'r' ) } or die;} ],
    'a do block in a do block'      => [ 0, q{my $fh = do { do { IO::File->new( $path, 'r' ) } } // die;} ],
    'stored in a hash, or die'      => [ 0, q{$self->{fh} = IO::File->new( $path, 'r' ) or die;} ],
    'an open method, or die'        => [ 0, q{my $fh = IO::File->new; $fh->open( $path, 'r' ) or die "$path: $!";} ],
);

$check_table->(
    'tested in the next statement',
    $critic,
    'with a postfix unless'      => [ 0, q{my $fh = IO::File->new( $path, 'r' ); die "$path: $!" unless $fh;} ],
    'with a postfix if'          => [ 0, q{my $fh = IO::File->new( $path, 'r' ); die "$path: $!" if !$fh;} ],
    'with or'                    => [ 0, q{my $fh = IO::File->new( $path, 'r' ); $fh or die "$path: $!";} ],
    'with defined and or'        => [ 0, q{my $fh = IO::File->new( $path, 'r' ); defined $fh or die;} ],
    'by an if'                   => [ 0, q{my $fh = IO::File->new( $path, 'r' ); if ( !$fh ) { die "$path: $!" }} ],
    'without my'                 => [ 0, q{$fh = IO::File->new( $path, 'r' ); die unless $fh;} ],
    'a hash element'             => [ 0, q{$h{fh} = IO::File->new( $path, 'r' ); die unless $h{fh};} ],
    'a hash element, spaced out' => [ 0, q{$self->{fh} = IO::File->new( $path, 'r' ); die unless $self->{ fh };} ],
    'a do block, assigned'       => [ 0, q{my $fh = do { local $/; IO::File->new( $path, 'r' ) }; die unless $fh;} ],
);

$check_table->(
    'passed on, for something else to check',
    $critic,
    'returned from a sub'               => [ 0, q{sub opener { return IO::File->new( $_[0], 'r' ) }} ],
    'the last statement of a sub'       => [ 0, q{sub opener { IO::File->new( $_[0], 'r' ) }} ],
    'returned with a postfix'           => [ 0, q{sub opener { return IO::File->new( $_[0], 'r' ) if $_[0] }} ],
    'an argument of a sub'              => [ 0, q{go( IO::File->new( $path, 'r' ) );} ],
    'an argument of a list op'          => [ 0, q{ok IO::File->new( $path, 'r' ), 'opens';} ],
    'an argument of a method'           => [ 0, q{$obj->add( IO::File->new( $path, 'r' ) );} ],
    'the last statement of a map'       => [ 0, q{my @fh = map { IO::File->new( $_, 'r' ) } @paths;} ],
    'the last statement of an anon sub' => [ 0, q{my $opener = sub { IO::File->new( $_[0], 'r' ) };} ],
);

$check_table->(
    'an open method on what is known to be an IO::* handle',
    $critic,
    'on a class name'                  => [ 1, q{IO::File->open( $path, 'r' );} ],
    'set without my'                   => [ 1, q{$fh = IO::File->new; $fh->open( $path, 'r' );} ],
    'set in an outer block'            => [ 1, q{my $fh = IO::File->new; if ($want) { $fh->open( $path, 'r' ); }} ],
    'set in the condition of an if'    => [ 1, q{if ( my $fh = IO::File->new ) { $fh->open( $path, 'r' ); }} ],
    'set in the same statement'        => [ 1, q{my $fh = IO::File->new and $fh->open( $path, 'r' );} ],
    'set from a constructor with args' => [ 1, q{my $fh = IO::File->new( $path, 'r' ) or die; $fh->open( $other, 'r' );} ],
);

$check_table->(
    'an open method on something whose class is not known',
    $critic,
    'a variable set nowhere'                => [ 0, q{$fh->open( $path, 'r' );} ],
    'a browser, say'                        => [ 0, q{my $browser = Some::Browser->new; $browser->open($url);} ],
    'set again from something else'         => [ 0, q{my $fh = IO::File->new; $fh = get_handle(); $fh->open( $path, 'r' );} ],
    'an argument of the sub'                => [ 0, q{sub f { my ($fh) = @_; $fh->open( $path, 'r' ); }} ],
    'declared again in an inner block'      => [ 0, q{my $fh = IO::File->new; { my ($fh) = @_; $fh->open( $path, 'r' ); }} ],
    'set in another sub'                    => [ 0, q{sub f { my $fh = IO::File->new } sub g { $fh->open( $path, 'r' ); }} ],
    'through a hash'                        => [ 0, q{$self->{fh}->open( $path, 'r' );} ],
    'through a hash set from a constructor' => [ 0, q{$self->{fh} = IO::File->new; $self->{fh}->open( $path, 'r' );} ],
    'set after the call'                    => [ 0, q{$fh->open( $path, 'r' ); my $fh = IO::File->new;} ],
);

$check_table->(
    'not an opener',
    $critic,
    'a constructor with no arguments'  => [ 0, q{my $fh = IO::File->new; $fh->open( $path, 'r' ) or die;} ],
    'a constructor with an empty list' => [ 0, q{my $fh = IO::File->new(); $fh->open( $path, 'r' ) or die;} ],
    'a class that is not listed'       => [ 0, q{my $x = Some::Class->new($path);} ],
    'open as a class method'           => [ 0, q{Some::Class->open($path);} ],
    'a method that is not listed'      => [ 0, q{$fh->close;} ],
    'the builtin open'                 => [ 0, q{open( my $fh, '<', $path );} ],
    'a hash key'                       => [ 0, q{my %h = ( open => 1 );} ],
);

$check_table->(
    'configured',
    $critic_with->("classes = My::Handle\nmethods = reopen"),
    'a class named'                       => [ 1, q{my $fh = My::Handle->new($path); go();} ],
    'a method of a class named'           => [ 1, q{my $fh = My::Handle->new; $fh->reopen($path);} ],
    'a method of a class no longer named' => [ 0, q{my $fh = IO::File->new; $fh->reopen($path);} ],
    'a class no longer named'             => [ 0, q{my $fh = IO::File->new( $path, 'r' ); go();} ],
    'a method no longer named'            => [ 0, q{my $fh = My::Handle->new; $fh->open($path);} ],
);
$check_table->(
    'configured',
    $critic_with->('constructors = new connect'),
    'a constructor named'           => [ 1, q{my $db = IO::Socket->connect($path); go();} ],
    'a constructor no longer named' => [ 0, q{my $fh = IO::File->new_tmpfile; go();} ],
);

my @found;
foreach my $violation ( $critic->critique( \q{my $fh = IO::File->new( $path, 'r' ); go(); $fh->open($path);} ) ) {
    push @found, $violation->description;
}
is_deeply(
    \@found,
    [ 'The result of IO::File->new is not checked', 'The result of ->open is not checked' ],
    'the description names the class and the method',
);

done_testing;

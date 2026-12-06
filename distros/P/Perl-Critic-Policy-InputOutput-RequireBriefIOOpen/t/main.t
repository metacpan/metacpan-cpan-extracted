#!perl
use strict;
use warnings FATAL => 'all';

use re '/aa';

use 5.014;

=head1 NAME

t/main.t - which IO::* handles the policy reads as open too long, and which
it leaves alone

=head1 DESCRIPTION

Tables of snippets that must be reported and a table that must not.

A reported handle comes from an IO::* constructor or an C<open> method, and
nothing closes it, returns it or hands it on within the lines that the policy
allows, nor does its lexical go out of scope there.  The edges are the ways to
let a handle go, the scopes that end and those that do not, and the line limit.

=cut

use Test::More;
use Perl::Critic;

# Loaded so that a syntax error in it is a compile failure here rather than
# Perl::Critic reporting no such policy.  Named as a string below, which is
# what ProhibitUnusedImports cannot see.
use Perl::Critic::Policy::InputOutput::RequireBriefIOOpen ();    ## no critic (ProhibitUnusedImports)

# The anchored long name because -single-policy is a pattern.
my $POLICY = '^Perl::Critic::Policy::InputOutput::RequireBriefIOOpen$';

# -profile => q{} because Perl::Critic otherwise walks up from cwd looking for a
# .perlcriticrc, finds this dist's own, and runs every policy in it against
# these snippets.  A configured case passes its profile as a string instead.
my $critic_with = sub {
    my ($config) = @_;
    my $profile = defined $config ? \"[InputOutput::RequireBriefIOOpen]\n$config\n" : q{};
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

# Ten lines that do not touch the handle: more than the nine that the policy
# allows by default.
my $LONG = join q{}, map { "go($_);\n" } 1 .. 10;
my $OPEN = qq{my \$fh = IO::File->new( \$path, 'r' ) or die;\n};

$check_table->(
    'open too long',
    $critic,
    'never closed, in a long block'              => [ 1, qq{sub f {\n$OPEN$LONG}\n} ],
    'closed too late'                            => [ 1, qq{sub f {\n$OPEN$LONG\$fh->close;\ngo();\n}\n} ],
    'a lexical of the file'                      => [ 1, qq{$OPEN\ngo();\n} ],
    'a package variable'                         => [ 1, qq{sub f {\nour \$fh = IO::File->new( \$path, 'r' ) or die;\n}\n} ],
    'a variable declared nowhere'                => [ 1, qq{sub f {\n\$fh = IO::File->new( \$path, 'r' ) or die;\n}\n} ],
    'IO::Dir'                                    => [ 1, qq{sub f {\nmy \$dh = IO::Dir->new(\$dir) or die;\n$LONG}\n} ],
    'an open method, the scope long'             => [ 1, qq{sub f {\nmy \$fh = IO::File->new;\n\$fh->open( \$path, 'r' ) or die;\n$LONG}\n} ],
    'a different handle closed'                  => [ 1, qq{sub f {\n$OPEN\$other->close;\n$LONG}\n} ],
    'closed in a named sub inside'               => [ 1, qq{sub f {\n$OPEN sub done { \$fh->close }\n$LONG}\n} ],
    'stored elsewhere too late'                  => [ 1, qq{sub f {\n$OPEN$LONG\$self->{fh} = \$fh;\n}\n} ],
    'a return on failure is no close'            => [ 1, qq{sub f {\nmy \$fh = IO::File->new( \$path, 'r' ) or return;\n$LONG}\n} ],
    'the scope of an if, too long'               => [ 1, qq{if ( my \$fh = IO::File->new( \$path, 'r' ) ) {\n$LONG}\n} ],
    'a state variable, which outlives its scope' => [ 1, qq{sub f {\nstate \$fh = IO::File->new( \$path, 'r' );\n}\n} ],
    'closed before it opens'                     => [ 1, qq{sub f {\nmy \$fh;\nclose(\$fh);\n\$fh = IO::File->new( \$path, 'r' ) or die;\n$LONG}\n} ],
    'a return inside a closure'                  => [ 1, qq{sub f {\n$OPEN my \$cb = sub { return 1 };\n$LONG}\n} ],
    'a lexical declared outside the sub'         => [ 1, qq{my \$fh;\nsub f {\n\$fh = IO::File->new( \$path, 'r' ) or die;\n}\n} ],
);

$check_table->(
    'let go in time',
    $critic,
    'the scope ends soon'                    => [ 0, qq{if (\$want) {\n$OPEN go(\$fh);\n}\n} ],
    'the scope of a sub ends soon'           => [ 0, qq{sub f {\n$OPEN print {\$fh} 1;\n}\n} ],
    'closed with a method'                   => [ 0, qq{sub f {\n$OPEN go(\$fh);\n\$fh->close;\n$LONG}\n} ],
    'closed with the builtin'                => [ 0, qq{sub f {\n$OPEN close(\$fh);\n$LONG}\n} ],
    'undef'                                  => [ 0, qq{sub f {\n$OPEN undef \$fh;\n$LONG}\n} ],
    'assigned undef'                         => [ 0, qq{sub f {\n$OPEN \$fh = undef;\n$LONG}\n} ],
    'returned'                               => [ 0, qq{sub f {\n$OPEN return \$fh if \$want;\n$LONG}\n} ],
    'stored in a hash at once'               => [ 0, qq{sub f {\n$OPEN \$self->{fh} = \$fh;\n$LONG}\n} ],
    'copied to another variable'             => [ 0, qq{sub f {\n$OPEN my \$keep = \$fh;\n$LONG}\n} ],
    'pushed onto an array'                   => [ 0, qq{sub f {\n$OPEN push \@handles, \$fh;\n$LONG}\n} ],
    'put in a constructor'                   => [ 0, qq{sub f {\n$OPEN my \$h = { fh => \$fh };\n$LONG}\n} ],
    'captured by a closure'                  => [ 0, qq{sub f {\n$OPEN my \$reader = sub { \$fh->getline };\n$LONG}\n} ],
    'the scope of an if ends soon'           => [ 0, qq{if ( my \$fh = IO::File->new( \$path, 'r' ) ) {\ngo(\$fh);\n}\n} ],
    'in parentheses, the scope ends soon'    => [ 0, qq{sub f {\n( my \$fh = IO::File->new( \$path, 'r' ) ) or die;\ngo(\$fh);\n}\n} ],
    'an open method, the scope ends soon'    => [ 0, qq{sub f {\nmy \$fh = IO::File->new;\n$LONG\$fh->open( \$path, 'r' ) or die;\ngo(\$fh);\n}\n} ],
    'declared in an if, opened in its block' => [ 0, qq{if ( my \$fh = IO::File->new ) {\n$LONG\$fh->open( \$path, 'r' ) or die;\ngo(\$fh);\n}\n} ],
    'declared far up, the scope ends soon'   => [ 0, qq{sub f {\nmy \$fh;\n$LONG\$fh = IO::File->new( \$path, 'r' ) or die;\ngo(\$fh);\n}\n} ],
);

$check_table->(
    'not a handle that this follows',
    $critic,
    'stored in a hash'            => [ 0, qq{sub f {\n\$self->{fh} = IO::File->new( \$path, 'r' ) or die;\n$LONG}\n} ],
    'an element of a hash'        => [ 0, qq{sub f {\n\$h{fh} = IO::File->new( \$path, 'r' ) or die;\n$LONG}\n} ],
    'opened through a hash'       => [ 0, qq{sub f {\n\$self->{fh}->open( \$path, 'r' ) or die;\n$LONG}\n} ],
    'returned at once'            => [ 0, qq{sub f {\nreturn IO::File->new( \$path, 'r' );\n$LONG}\n} ],
    'a constructor with nothing'  => [ 0, qq{sub f {\nmy \$fh = IO::File->new;\n$LONG}\n} ],
    'a class that is not listed'  => [ 0, qq{sub f {\nmy \$x = Some::Class->new(\$path);\n$LONG}\n} ],
    'a receiver of unknown class' => [ 0, qq{sub f {\n\$browser->open(\$url) or die;\n$LONG}\n} ],
    'the builtin open'            => [ 0, qq{sub f {\nopen( my \$fh, '<', \$path ) or die;\n$LONG}\n} ],
);

$check_table->(
    'configured',
    $critic_with->('lines = 20'),
    'closed within the lines' => [ 0, qq{sub f {\n$OPEN$LONG\$fh->close;\n$LONG}\n} ],
    'closed after the lines'  => [ 1, qq{sub f {\n$OPEN$LONG$LONG\$fh->close;\n}\n} ],
);
$check_table->(
    'configured as RequireCheckedIOOpen is',
    $critic_with->('classes = My::Handle'),
    'a class named'           => [ 1, qq{sub f {\nmy \$fh = My::Handle->new(\$path);\n$LONG}\n} ],
    'a class no longer named' => [ 0, qq{sub f {\n$OPEN$LONG}\n} ],
);

my @found;
foreach my $violation ( $critic->critique( \qq{sub f {\n$OPEN$LONG}\n} ) ) {
    push @found, $violation->line_number . q{ } . $violation->description;
}
is_deeply( \@found, ['2 The handle from IO::File->new is open too long'], 'the report is at the opener, and names it' );

done_testing;

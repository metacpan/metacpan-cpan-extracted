package main;

use strict;
use warnings;
use Test2::V0;
use Carp                      qw(croak);
use File::Find                ();
use File::Spec                ();
use File::Temp                qw(tempfile);
use FindBin                   ();
use Pod::Checker              ();
use Math::RiceMath::Sequences ();

sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $lib  = File::Spec->catdir( $root, 'lib' );
my @modules;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms;
        }
    },
    $lib,
);
ok( scalar @modules, 'distribution contains modules' );

# Given every module, when checked, then POD has no errors or warnings and has standard sections.
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2, -quiet => 1 );
    $checker->parse_from_file($path);
    is( $checker->num_errors,   0, "$path: no POD errors" );
    is( $checker->num_warnings, 0, "$path: no POD warnings" );
    my $text = _read($path);
    my ($pod) = $text =~ /^__END__\n(.*)\z/xms;
    for my $section (qw(NAME SYNOPSIS DESCRIPTION AUTHOR)) {
        like( $pod // q{}, qr/^=head1[ ]\Q$section\E\n\n\s*\S/mxs, "$path: $section" );
    }
    like( $pod // q{}, qr/^=head1[ ](?:COPYRIGHT[ ]AND[ ])?LICENSE\n\n\s*\S/mxs, "$path: license" );
}

my $text = _read( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Sequences.pm' ) );
my ($pod) = $text =~ /^__END__\n(.*)\z/xms;
$pod //= q{};

# Given the main POD, when headings are read, then all thirteen sections occur in order.
my @headings = $pod =~ /^=head1[ ]([^\n]+)$/gxms;
is( \@headings,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    'required CPAN sections in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'author home page' );

# Given every export, when its POD is read, then its own heading has useful documentation.
my @examples;
my $example_output = q{};
for my $name (@Math::RiceMath::Sequences::EXPORT_OK) {
    my ($section) = $pod =~ /^=head2[ ]\Q$name\E(?:\([^\n]*\))?\n(.*?)(?=^=head[12]|\z)/xms;
    like( $section // q{}, qr/\S/xms, "$name: nonempty function documentation" );
    for my $field (qw(Call Inputs Result Errors)) {
        my ($content) = grep {/^B<\Q$field\E:>/xms} split /\n\n/xms, $section // q{};
        $content //= q{};
        $content =~ s/\AB<\Q$field\E:>//xms;
        like( $content, qr/\S/xms, "$name: $field is nonempty" );
        unlike( $content, qr/^B</xms, "$name: $field has its own paragraph" );
    }
    my $verbatim    = qr/(?:[ ]{4}[^\n]*\n)+/xms;
    my $output_note = qr/Output:[ ]C<<[ ](.*?)[ ]>>[.]/xms;
    my ( $example, $expected ) = ( $section // q{} ) =~ /^($verbatim)\n$output_note/xms;
    ok( defined $example && defined $expected, "$name: copyable example with output" );
    if ( defined $example && defined $expected ) {
        push @examples, "{\n$example}\n";
        $example_output .= "$expected\n";
    }
}

# Given the synopsis, when executed by Perl, then it succeeds and prints actual results.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/xms;
my @code = ( $synopsis // q{} ) =~ /^[ ]{4}([^\n]*)$/gxms;
ok( scalar @code, 'synopsis contains a verbatim code block' );
my $code = join "\n", @code;
unlike(
    $code,
    qr/\$VERSION|\$Math::RiceMath::Sequences::VERSION/xms,
    'synopsis does more than print VERSION'
);
like( $code, qr/use[ ]strict;/xms,   'synopsis enables strict' );
like( $code, qr/use[ ]warnings;/xms, 'synopsis enables warnings' );
my ( $fh, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
print {$fh} $code or croak "write synopsis: $!";
close $fh         or croak "close synopsis: $!";
alarm 45;
open my $pipe, '-|', $^X, "-I$lib", $path or croak "run synopsis: $!";
my $output = do { local $/ = undef; <$pipe> };
ok( close($pipe), 'synopsis exits zero' );
alarm 0;
like( $output // q{}, qr/\S/xms, 'synopsis prints results' );
is( $output, "6765\n792\n4\n", 'synopsis prints the documented results' );

# Given function examples, when run together, then each prints its documented result.
my ( $examples_fh, $examples_path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
print {$examples_fh} "use strict;\nuse warnings;\nuse Math::RiceMath::Sequences ();\n", @examples
    or croak "write function examples: $!";
close $examples_fh or croak "close function examples: $!";
alarm 45;
open my $examples_pipe, '-|', $^X, "-I$lib", $examples_path
    or croak "run function examples: $!";
my $actual = do { local $/ = undef; <$examples_pipe> };
ok( close($examples_pipe), 'function examples exit zero' );
alarm 0;
is( $actual, $example_output, 'function examples print the documented results' );

# Given Changes, when read in either distribution layout, then it names the current version.
my $changes_path = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes_path, 'Changes exists' );
my $version = $Math::RiceMath::Sequences::VERSION;
$version =~ s/\Av//xms;
like(
    _read($changes_path),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms,
    'Changes names the current version'
);

done_testing;

1;

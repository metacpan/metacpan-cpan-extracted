#!perl
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use lib "$FindBin::Bin/lib";
use PodliteRun qw(run_perl);

unless ( $ENV{RELEASE_TESTING} ) {
    plan( skip_all => "Author tests not required for installation" );
}

my $file = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, 'lib', 'Podlite.pm' );
open my $fh, '<:encoding(UTF-8)', $file or die "Cannot read $file: $!";
my $pod = do { local $/; <$fh> };
close $fh;
$pod =~ s/\A.*?^__END__\n//ms;

# Text of a section up to the next heading of the same or a higher level...
sub section {
    my ($title) = @_;
    $pod =~ /^=head(\d) \Q$title\E\n/m or return '';
    my ( $level, $rest ) = ( $1, substr( $pod, $+[0] ) );
    $rest =~ s/^=head[1-$level] .*//ms;
    return $rest;
}

sub covers {
    my ( $title, @words ) = @_;
    my $text = section($title);
    ok( index( $text, $_ ) >= 0, "$title mentions $_" ) for @words;
}

covers( 'SYNOPSIS',    '=begin data', '<DATA>' );
covers( 'DESCRIPTION', 'no Podlite;', '__END__', 'main::DATA', '=data-table', 'compile-time error', 'C<=fixture>',
    'continue the configuration' );

covers( 'General syntactic structure', 'first non-blank character', 'indented directive', 'whitespace',
    '=set', '=include', '=boundary', 'C<=fixture>', 'virtual margin', 'starts left of', 'parentheses or braces',
    'assigns it', 'own scopes', 'only C<:caption>' );

covers( 'Standard configuration options', 'hidden until the reader opens it', 'lower-level content', ':masked',
    'GE<lt>E<gt>', 'C<< :key<a,b> >>', 'C<:key(True)>', "C<:key('')>", 'in which the block is written' );

covers( 'Block types', '=data-table', ':src', 'recovery', 'no longer a block', 'C<=resource>', 'its caption',
    'Groups', 'next directive, indented or not', 'is C<present> when it is', 'overrides it' );

covers( 'Markup codes', 'GE<lt>E<gt>', 'WE<lt>E<gt>', 'AE<lt>E<gt>', ':download', ':new :title',
    'in which it is written', 'YE<lt>E<gt> are reserved' );

covers( 'Version 3.0 Features', '=boundary', '=set', '=data-table', 'header=present', 'directive', 'Introduced in 1.0',
    'Introduced in 2.0', 'Selector predicates', 'Universal pattern', 'Internal addresses', 'C<:absent>',
    'Tests of the specification', 'scope of C<=alias>', 'defaults to C<present>', 'syntax of blocks',
    'C<doc:> links', 'summary row of ME<lt>E<gt>', 'tests and', 'C<:notice>, corrected in 2.0.1',
    'override the format of a C<data:> source', 'a selector expression', 'listed at the end',
    'paragraphs of the tests', 'ahead of C<:caption>' );
is( scalar( () = $pod =~ /^=head2 Version 3\.0 Features$/mg ), 1, 'one Version 3.0 Features heading' );
ok( $pod !~ /^=head2 Version 2\.0 Features$/m, 'no Version 2.0 Features heading' );

covers( 'EXAMPLES', '=set', 'data-table :src', 'header=present', '=begin fixture', '=data sample' );

# Every example runs through the filter and prints exactly what it should...
{
    my %prints = (
        'Basic Documentation' => '',
        'Task List'           => '',
        'Table with Caption'  => '',
        'Notification Block'  => '',
        'Markdown Block'      => "Config: My Project v1.0\n",
        'Embedded Data'       => "rows: 1\n",
        'Test Block'          => "real\n",
    );
    my $examples = section('EXAMPLES');
    my @parts = split /^=head2 (.*)\n/m, $examples;
    shift @parts;
    my %seen;
    while ( my ( $title, $body ) = splice @parts, 0, 2 ) {
        $seen{$title}++;
        my $code = join '', grep { /^    / || /^\s*$/ } split /^/, $body;
        $code =~ s/^    //mg;
        $code = "use Podlite;\n$code" unless $code =~ /^use Podlite;/m;
        my $run = run_perl($code);
        ok( $run->{exit} == 0 && $run->{stderr} eq '', "example runs: $title" ) or diag( $run->{stderr} );
        is( $run->{stdout}, $prints{$title}, "example prints: $title" );
    }
    is( $seen{$_}, 1, "example found once: $_" ) for sort keys %prints;
}

covers( 'VERSION',      '3.00', 'specification 3.0' );
covers( 'DIAGNOSTICS',  'unclosed =begin', 'without =begin', 'does not close', 'malformed =' );
covers( 'DEPENDENCIES', 'Filter::Util::Call', '5.10.1' );
covers( 'LIMITATIONS',  'package C<main>', 'heredoc', 'C<:key>', 'C<=cut>', 'In the filtered code',
    'C<    =test + 1>', 'does not run or check test blocks', 'indents it' );
covers( 'SEE ALSO',     'https://podlite.org/v3.0/specification', '/blob/v3.0/Specification.pod6' );

# Both kinds of specification links point at version 3.0 in every published text...
for my $name ( 'lib/Podlite.pm', 'README', 'README.md' ) {
    my $path = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, split m{/}, $name );
    open my $in, '<', $path or die "Cannot read $path: $!";
    my $text = do { local $/; <$in> };
    close $in;
    ok( $text =~ m{podlite\.org/v3\.0/specification}, "$name links the 3.0 page" );
    ok( $text =~ m{podlite-specs/blob/v3\.0/}, "$name links the 3.0 source" );
    ok( $text !~ m{podlite\.org/v2\.0/|podlite-specs/blob/v2\.}, "$name has no 2.0 link" );
    ok( $text !~ m{podlite\.org/specification}, "$name has no unversioned page link" );
    ok( $text !~ m{Filter::Simple|Makefile\.PL}, "$name names neither Filter::Simple nor Makefile.PL" );
}

done_testing();

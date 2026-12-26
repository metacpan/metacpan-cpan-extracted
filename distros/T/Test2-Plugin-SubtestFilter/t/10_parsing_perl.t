use Test2::V0;
use Test2::Plugin::SubtestFilter ();
use File::Temp qw(tempfile);

# Source which must not hide the subtests written after it
my %before = (
    'division'               => 'my $half = 10 / 2;',
    'two divisions'          => "my \$a = 10 / 2;\nmy \$b = \$a / 5;",
    'defined-or'             => 'my $x = $ENV{NOPE} // "y";',
    'apostrophe in qw'       => q{my @w = qw(don't);},
    'apostrophe in heredoc'  => "my \$h = <<~EOF;\n    don't {\n    EOF",
    'quote in a match'       => 'my $ok = "x" =~ /[\'"{]/;',
    'quote in split'         => q{my @p = split /'/, "a";},
    'punctuation variables'  => 'local $" = ", "; local $\' = 1;',
    'indented tag in heredoc' => "my \$h = <<'END';\n  END\n}\nEND",
    'space after qr'         => 'my $re = qr /#/;',
    'qw with # delimiters'   => 'my @w = qw#x y#;',
    'spaced substitution'    => '$s =~ s /#//;',
    'heredoc tag with hyphen' => "my \$h = <<\"END-TEXT\";\n}\nEND-TEXT",
    'variable named qw'      => 'my $x = $qw / 2;',
);

for my $name (sort keys %before) {
    my ($fh, $file) = tempfile(SUFFIX => '.t', UNLINK => 1);
    print $fh "$before{$name}\nsubtest outer => sub { subtest target => sub { }; };\nmy \$u = 'u'; # a/b\n";
    close $fh or die $!;

    my $paths = Test2::Plugin::SubtestFilter::_parse_subtest_structure($file);
    is $paths, [['outer'], ['outer', 'target']], $name;
}

{
    my ($fh, $file) = tempfile(SUFFIX => '.t', UNLINK => 1);
    print $fh "my \$text = <<END; subtest target => sub { };\nbody\nEND\n";
    close $fh or die $!;
    is Test2::Plugin::SubtestFilter::_parse_subtest_structure($file), [['target']], 'code after a heredoc mark';
}

my ($fh, $file) = tempfile(SUFFIX => '.t', UNLINK => 1);
print $fh "my %handlers = (subtest_helper => sub { });\n";
close $fh or die $!;
is Test2::Plugin::SubtestFilter::_parse_subtest_structure($file), [], 'subtest_helper is not a subtest';

done_testing;

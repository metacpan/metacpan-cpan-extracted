use v5.36;
use Test::More;
use File::Temp qw(tempfile);
use File::Spec;
use Cwd qw(abs_path);
use Math::Rmath;

# Execute trusted source-distribution documentation, not user-supplied text.
# Every fenced Perl block is independent; expressions in example tables have
# the documented default-import setup. Child output must not corrupt TAP.
open my $fh,'<','USAGE.md' or die "USAGE.md: $!";
my $text = do { local $/; <$fh> };
my @examples;
while ($text =~ /^```perl\s*\n(.*?)^```\s*$/msg) {
    push @examples,["Perl block ".(1+@examples),$1];
}
my %public = map { $_=>1 } (@Math::Rmath::EXPORT_OK,'Math::Rmath::sort');
my ($tutorial) = split /^## Troubleshooting/m,$text;
for my $line (split /\n/,$tutorial) {
    next unless $line =~ /^\|/;
    while ($line =~ /`([^`]+)`/g) {
        my $code = $1;
        next unless $code =~ /\A([\w:]+)\(/ && $public{$1};
        push @examples,[$code,"use v5.36;\nuse Math::Rmath;\n$code;\n"];
    }
}
cmp_ok(scalar @examples,'>',130,'many executable blocks and table examples discovered');
my @inc = map { '-I'.abs_path($_) } grep { -d $_ } qw(blib/lib blib/arch);
for my $example (@examples) {
    my ($label,$code) = @$example;
    my ($script,$path) = tempfile(SUFFIX=>'.pl',UNLINK=>1);
    print {$script} "BEGIN { open STDOUT, '>', File::Spec->devnull or die \$!; }\n",
        $code;
    close $script or die "close example: $!";
    my $status = system($^X,'-MFile::Spec',@inc,$path);
    is($status,0,$label);
}
done_testing;

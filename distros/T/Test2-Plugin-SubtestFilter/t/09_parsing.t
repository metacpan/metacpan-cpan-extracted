use Test2::V0;
use lib 't/lib';
use TestHelper;

sub check_filter {
    my ($filter, @expected) = @_;
    my $tap = run_test_file('t/examples/parsing.t', $filter);
    my @ran = $tap =~ /^\s*ok \d+ - (.+) \{$/mg;
    is \@ran, \@expected, "executed subtests for /$filter/";
}

check_filter('^a$', qw(a child leaf other));
check_filter('^a child$', qw(a child leaf));
check_filter('0', 'test0');
check_filter("^quotes '\$", 'quotes', "'");
check_filter('^quotes say "x"$', 'quotes', 'say "x"');
check_filter('^comments real$', qw(comments real));
check_filter('^docs real$', qw(docs real));
check_filter('^apostrophe real$', qw(apostrophe real));
check_filter('fake');
check_filter('^docs example$');
check_filter('^a b$', 'a b');
check_filter('^a deep$');
for my $name (qw(string single quoted array match replace slash braced substitution compiled)) {
    check_filter("^hash $name\$", 'hash', $name);
}

done_testing;

use strict;
use warnings;
use Test::More;

use App::PPE;

sub run_with {
    my ($input) = @_;
    my $output = '';
    open my $in, '<', \$input or die $!;
    open my $out, '>', \$output or die $!;
    local *STDIN = $in;
    my $selected = select $out;
    App::PPE->new(color => 0)->run;
    select $selected;
    return $output;
}

is run_with("starting\n\ndone\n"), "starting\n\ndone\n", 'lines which are not errors';
is run_with("last line"), "last line\n", 'a line without a newline';
is run_with(qq{syntax error at /home/x/foo.pl line 52, near "\$foo:"\nbye\n}),
    "foo.pl:52: [CRITICAL] (F) syntax error, near \$foo\nbye\n", 'an error among other lines';

subtest 'options' => sub {
    is_deeply [App::PPE->parse_options()], [{}, []], 'none';
    is_deeply [App::PPE->parse_options('--no-color', 'error.log')], [{ color => undef }, ['error.log']], 'no color';
};

done_testing;

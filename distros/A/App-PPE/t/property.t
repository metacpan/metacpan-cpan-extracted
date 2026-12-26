use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
use Test2::Tools::FastCheck;
use App::PPE;

my $ppe = App::PPE->new(color => 0);
my $word = fc->constant_from(qw(starting request done user));

property 'the parts of a syntax error are shown' =>
    [ fc->constant_from(qw(foo bar)), fc->integer(min => 1, max => 100000), $word ], sub {
    my ($name, $line, $near) = @_;
    is $ppe->prettify_perl_error(qq{syntax error at /tmp/$name.pl line $line, near "$near"\n}),
        "$name.pl:$line: [CRITICAL] (F) syntax error, near $near";
};

property 'a line which is not an error is returned as it is' => [ fc->array($word, max_length => 5) ], sub {
    my ($words) = @_;
    my $line = "@$words\n";
    is $ppe->prettify_perl_error($line), $line;
};

done_testing;

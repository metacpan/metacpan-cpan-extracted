use strict;
use warnings;
use utf8;
use Test::More;

{
    package Wide;
    use namespace::allclean;
    sub Ā { 1 }
    sub é { 1 }
    sub 猫 { 1 }
    sub plain { 1 }
}

ok !Wide->can($_), "$_ is cleaned" for qw(Ā é 猫 plain);

done_testing;

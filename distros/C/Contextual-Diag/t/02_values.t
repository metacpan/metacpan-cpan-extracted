use strict;
use warnings;
use Test2::V0;
use Contextual::Diag;

local $SIG{__WARN__} = sub { };

package Local::False {
    use overload bool => sub { 0 }, '0+' => sub { 7 }, q{""} => sub { 'no result' }, fallback => 1;
}

package Local::Box {
    sub new { bless [ ref $_[0], $_[1] ], 'Local::Box' }
}

my $zero = contextual_diag(0);
is "$zero", '0', 'zero as a string';

my $false = contextual_diag(bless [], 'Local::False');
is "$false", 'no result', 'a false object as a string';
is 0 + $false, 7, 'a false object as a number';

my $undef = contextual_diag(undef);
is "$undef", '', 'undef as a string';
is 0 + $undef, 0, 'undef as a number';

my $box = contextual_diag(Local::Box->new(1));
my $copy = $box->new(2);
is [ ref $copy, @$copy ], [ 'Local::Box', 'Local::Box', 2 ], 'new of the wrapped object';

{
    local $SIG{__WARN__} = sub { $box->can('new') if $_[0] =~ /OBJREF/ && !our $nested++ };
    is ref $box->new(3), 'Local::Box', 'a warning handler which calls a method';
}

done_testing;

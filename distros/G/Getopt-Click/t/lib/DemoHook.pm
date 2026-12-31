package DemoHook;

use strict;
use warnings;

use Getopt::Click;

&clickHook
(
  before => sub
  {
    my ($opts, $argv, $method) = @_;
    for my $x (qw (I D))
      {
        $opts->{$x} = [grep { m/^-$x/ } @$argv];
        @$argv = grep { ! m/^-$x/ } @$argv;
      }
    $opts->{method} = $method;
  },
);

&clickHook
(
  after => sub
  {
    my ($opts, $argv) = @_;
    die ("Too many files\n") if (@$argv > 2);
  },
);

&click ('name=s -- Name -- bob');
sub compile
{
  my ($opts, @args) = @_;
  return [$opts, @args];
}

1;

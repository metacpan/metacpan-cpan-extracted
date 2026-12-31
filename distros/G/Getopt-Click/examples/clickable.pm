package clickable;

use strict;
use warnings;

use Getopt::Click;

&click (<< "EOF");
  count|c=i       -- Number of greetings     -- 1
  name=s@         -- People to greet         -- world
EOF
sub hello
{
  my ($opts, @args) = @_;

  for my $name (@{ $opts->{name} })
    {
      print "Hello $name\n" for (1 .. $opts->{count});
    }

  return 0;
}

1;

package Demo;

use strict;
use warnings;

use Getopt::Click;

our @closed;

sub new
{
  my $class = shift;
  return bless {@_}, $class;
}

sub finish
{
  my $self = shift;
  push @closed, $self->{path};
}

&click (<< "EOF");
  verbose|v        -- Be noisy
  level+           -- Level
  name=s           -- Name            -- bob
  count|c=i        -- Count           -- 1
  ratio=f          -- Ratio           -- 0.5
  maybe:s          -- Optional value
  list=s@          -- List            -- a,b
  ints=i@          -- Integers
  hash=s%          -- Hash            -- k=v
  clist=s@,        -- Compact list    -- a,b
  cints=i@,        -- Compact integers
  chash=s%,        -- Compact hash    -- k=v
  with-dash=s      -- With dash       --
EOF
sub hello
{
  my ($opts, @args) = @_;
  return wantarray ? ($opts, @args) : 3;
}

&click ('name=s -- Name -- bob');

=head2 sub wrong

sub wrong
{
}

=cut

# sub wrong2 {

  sub indented
  {

=head2 indented

=cut

    use strict; # Comment

    my $name = shift;
    my (undef, %opts) = @_;
    return [$name, \%opts];
  }

&click ('limit=i -- Limit -- 10', ['path=s -- Path -- /tmp', dtor => 'finish']);
sub object
{
  my $self = shift;
  my ($limit, $opts, @args) = @_;
  return [ref ($self), {%$self}, $limit, $opts, @args];
}

&click ();
sub class { my ($class, %opts) = @_; return $class }

1;

package SQLAXSShim;
use strict;
use warnings;

# Loaded into somebody else's tests (xt/upstream.t): every statement a SQL::Abstract object generates is generated
# again by SQL::Abstract::Pg and SQL::Abstract::XS objects with the same options, and the two are compared. The
# caller gets what it would have got without us.
use Data::Dumper ();
use Scalar::Util qw(refaddr);
use SQL::Abstract::Pg;
use SQL::Abstract::XS;
use Storable ();

my (%options, %count, @different);
our $inside;

sub copy { [
  map {
    ref $_
      ? eval { Storable::dclone($_) } // $_
      : $_
  } @_
] }

sub dump_result {
  local ($Data::Dumper::Sortkeys, $Data::Dumper::Indent) = (1, 0);
  return Data::Dumper::Dumper(\@_);
}

sub compare {
  my ($method, $self, @args) = @_;
  my $options = $options{refaddr $self} or return;
  my $xs      = eval { SQL::Abstract::XS->new(@{copy(@$options)}) };
  return $count{'options that are not supported'}++ unless $xs;
  my $pg = eval { SQL::Abstract::Pg->new(@{copy(@$options)}) } or return;

  local $SIG{__WARN__} = sub { };
  for my $list (1, 0) {
    my @want  = eval { $list ? $pg->$method(@{copy(@args)}) : scalar $pg->$method(@{copy(@args)}) };
    my $error = $@;
    my @got   = eval { $list ? $xs->$method(@{copy(@args)}) : scalar $xs->$method(@{copy(@args)}) };
    if    ($@ && $error) { $count{'rejected by both'}++ }
    elsif ($@)           { $count{'strict: ' . $@ =~ s/ at \S+ line \d+\.\n//r =~ s/".*"/.../r}++ }
    elsif (!$error && dump_result(@got) eq dump_result(@want)) { $count{identical}++ }
    else {
      $count{different}++;
      push @different,
        "$method(" . dump_result(@args) . ') got ' . dump_result(@got) . ' and not ' . ($error || dump_result(@want));
    }
  }
}

{
  no strict 'refs';
  no warnings 'redefine';
  my $new = \&SQL::Abstract::new;
  *{'SQL::Abstract::new'} = sub {
    my $self = $new->(@_);
    $options{refaddr $self} = [@_[1 .. $#_]] if ref $self eq 'SQL::Abstract' || ref $self eq 'SQL::Abstract::Pg';
    return $self;
  };
  for my $method (qw(select insert update delete where values)) {
    my $original = \&{"SQL::Abstract::$method"};
    *{"SQL::Abstract::$method"} = sub {
      if (!$inside && ref $_[0] eq 'SQL::Abstract') { local $inside = 1; compare($method, @_) }
      goto &$original;
    };
  }
}

END {
  return unless my $file = $ENV{SQLAXS_SHIM_RESULTS};
  open my $handle, '>>', $file or die "$file: $!";
  print $handle "count\t$_\t$count{$_}\n" for sort keys %count;
  print $handle "different\t", s/\s+/ /gr, "\n" for @different;
  close $handle;
}

1;

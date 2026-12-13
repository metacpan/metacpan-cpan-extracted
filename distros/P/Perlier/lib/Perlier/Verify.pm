package Perlier::Verify;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Proves (as far as perl itself can tell) that formatting changed nothing
# but layout:
#   1. both versions compile to the same op tree, compared as B::Deparse
#      output with explicit parentheses (-p), so precedence changes show;
#   2. comments, POD and heredoc bodies are the same, in the same order
#      (they are not in the op tree); <<~ bodies as the strings perl makes
#      of them; `# line` directives where perl reads them, at column 0;
#   3. the formatted version parses without new errors.
# Compiling runs BEGIN blocks and `use`, exactly like `perl -c`.
#
# Compiling twice in fresh perls costs most of perlier's time. A file whose
# tokens and tree are the same, apart from quotes, trailing commas and
# semicolons (see _tokens) and parentheses perl reads as grouping only (see
# _grouping_parens), with whitespace added or removed only where perl does
# not read it (see _spacing_matters), passes without. Anything else goes
# to B::Deparse; `full` (for xt/fast-verify.pl) sends all there.

use File::Spec;
use Config ();
use IPC::Run3 qw(run3);
use List::Util ();
use Perlier::Format::Node ();

# Lines of warnings, plain or from a logger, before a compile error
my $WARNING = qr/\b(?:is deprecated|is experimental)\b|\A\[[^\]]*\] /;

sub new($class, %opt) {
  return bless { %opt }, $class;
}

# Undef when equivalent, else a short reason. What is learned about the
# original is kept: statements left as written verify the same original
# against several results.
sub differences($self, $text, $out, $bytes, $out_bytes) {
  my $was = $self->_original($text, $bytes);
  my $tree_b = $self->{perlier}->parse($out);
  my $after = _opaque_parts($tree_b->root_node);
  return 'new parse errors' if $after->{errors} > $was->{parts}{errors};
  for my $kind ('comment', 'pod', 'heredoc_content', 'line directive') {
    return "$kind changed"
      if join("\0", @{$was->{parts}{$kind}}) ne join("\0", @{$after->{$kind}});
  }
  return
    if !$self->{full} &&
      _same_shape($was->{tokens}, _tokens($tree_b->root_node, $out));
  my $dep_a = $self->_original_deparse($was);
  return $dep_a->{why} if !$dep_a->{ok};
  # See _original_deparse
  $out_bytes =~ s/\b__LINE__\b/0/g;
  my ($ok_b, $dep_b) = $self->deparse($out_bytes);
  return 'formatted code does not compile' if !$ok_b;
  return 'op tree differs' if $dep_a->{text} ne $dep_b;
  return;
}

# Whether a reason is about the original: nothing in the result can help
sub about_original($class, $why) {
  return $why =~ /cannot verify/;
}

sub _original($self, $text, $bytes) {
  my $was = $self->{original};
  return $was if $was && $was->{bytes} eq $bytes;
  my $root = $self->{perlier}->parse($text)->root_node;
  return $self->{original} = {
    bytes => $bytes,
    parts => _opaque_parts($root),
    tokens => _tokens($root, $text),
  };
}

sub _original_deparse($self, $was) {
  return $was->{deparse} //= do {
    # __LINE__ compiles to the number of its line, which may change: the
    # same constant on both sides compares the rest. Strings and comments
    # are rewritten alike, and compared above as written.
    my $bytes = $was->{bytes} =~ s/\b__LINE__\b/0/gr;
    my ($ok, $dep) = $self->deparse($bytes);
    $ok
      ? { ok => !!1, text => $dep }
      : { ok => !!0, why => $self->_why($bytes, $dep) };
  };
}

sub _why($self, $bytes, $err) {
  # The error, not the warnings of the modules loaded before it
  my @lines = grep { /\S/ } split /\n/, $err;
  my $error = List::Util::first { $lines[$_] !~ $WARNING } 0 .. $#lines;
  my $why = join ' ',
    grep { defined } @lines[($error // 0) .. ($error // 0) + 2];
  # Which directories perl searched is longer than useful
  $why =~ s/ \(\@INC (?:entries checked|contains):.*?\)(?= at )//;
  return $self->compiles($bytes)
    ? "B::Deparse fails on the original, cannot verify: $why"
    : "original does not compile, cannot verify: $why";
}

my %CLOSER = map { $_ => 1 } (')', ']', '}');
# Where the grammar reads all a literal holds, perl reads its text as
# written: between two of its leaves, every byte counts
my %LITERAL = map { $_ => 1 } qw(
  string_literal interpolated_string_literal quoted_word_list command_string
  match_regexp quoted_regexp substitution_regexp transliteration_expression
  readline_expression
);
my %SIGN = map { $_ => 1 } qw(- + * & % < ? / .);

# Whether whitespace that appears or vanishes in the gap after leaf $i
# changes how perl reads the code. Perl guesses from spacing in a few places
# where the grammar does not:
# - a sign after a name or after the filehandle of print: `print $fh -1`
#   prints -1 to $fh, `print $fh - 1` a difference; so with <<, a heredoc
#   or a shift: `print $fh <<EOF`, `print $fh<<EOF`, and with a number
#   such as .5: `print $fh .5`, `print $fh.5`, which is $fh . 5
# - one word, as in Encode::KR::2022_KR, which the grammar may split
# - a bare v-string: 1.0.0 is "\1\0\0", 1.0 . 0 is "10"
# - a sigil before its block: $#{x}
# - a name and `(` after print: `print OUT (1)` prints 1 to OUT,
#   `print OUT(1)` what sub OUT returns, also for STDERR
sub _spacing_matters($leaves, $i) {
  my ($left, $right) = @$leaves[$i, $i + 1];
  return !!1 if $right->{text} eq '(' && _filehandle_name($leaves, $i);
  return !!1 if $left->{text} =~ /[\w:']\z/ && $right->{text} =~ /\A[\w:']/;
  return !!1
    if ($left->{type} eq 'number' && $right->{text} eq '.') ||
      ($left->{text} eq '.' && $right->{type} eq 'number');
  return !!1 if $left->{text} =~ /\A[\$\@%&*]#?\z/ && $right->{text} eq '{';
  return !!1
    if ($SIGN{$right->{text}} || $right->{text} =~ /\A(?:'|<<|\.\d)/) &&
      (_word($left) || _after_list_operator($leaves, $i));
  return (
    $i > 0 &&
    $SIGN{$left->{text}} &&
    (_word($leaves->[$i - 1]) || _after_list_operator($leaves, $i - 1))
  );
}

# A name, of a sub or a variable; text inside quotes is none
sub _word($leaf) {
  return !$leaf->{literal} && $leaf->{text} =~ /(?<![\w\$])[A-Za-z_]\w*\z/;
}

# Whether leaf $i may end the filehandle of print and its kind, as in
# `print ${fh}` or `say $1`
sub _after_list_operator($leaves, $i) {
  for my $k (reverse(($i > 6 ? $i - 6 : 0) .. $i - 1)) {
    my $leaf = $leaves->[$k];
    return !!0 if $leaf->{type} eq ';';
    return !!1 if _list_operator($leaf);
  }
  return !!0;
}

# Whether leaf $i is a bare name in the filehandle slot of print and its
# kind: `print OUT`, `print(OUT`
sub _filehandle_name($leaves, $i) {
  my $name = $leaves->[$i];
  return !!0 if $name->{literal} || $name->{text} !~ /\A[A-Za-z_][\w:']*\z/;
  my $k = _code_before($leaves, $i);
  $k = _code_before($leaves, $k)
    if $k > 0 && $leaves->[$k]{text} eq '(' && !$leaves->[$k]{literal};
  return $k >= 0 && _list_operator($leaves->[$k]);
}

# The index of the leaf before leaf $i that is no comment, else -1
sub _code_before($leaves, $i) {
  my $k = $i - 1;
  $k-- while $k >= 0 && $leaves->[$k]{type} eq 'comment';
  return $k;
}

sub _list_operator($leaf) {
  return (
    !$leaf->{literal} &&
    (Perlier::Format::Node::filehandle_operator($leaf->{type}) ||
      $leaf->{text} =~ /\ACORE::/ &&
        Perlier::Format::Node::filehandle_operator($leaf->{text}))
  );
}

sub _same_tokens($root_a, $text_a, $root_b, $text_b) {
  return _same_shape(_tokens($root_a, $text_a), _tokens($root_b, $text_b));
}

sub _same_shape($was, $is) {
  return !!0 if !$was || !$is || $was->{shape} ne $is->{shape};
  my $leaves = $was->{leaves};
  for my $i (0 .. $#{$was->{gaps}}) {
    my ($before, $after) = ($was->{gaps}[$i], $is->{gaps}[$i]);
    next if $before eq $after;
    return !!0 if _inside_literal($leaves, $i);
    # What lies between besides whitespace must be the same
    return !!0 if $before =~ s/\s+//gr ne $after =~ s/\s+//gr;
    next if ($before =~ /\s/) == ($after =~ /\s/);
    return !!0 if _spacing_matters($leaves, $i);
  }
  return !!1;
}

sub _inside_literal($leaves, $i) {
  my $id = $leaves->[$i]{literal};
  return $id && $id == ($leaves->[$i + 1]{literal} // 0);
}

# The tree as node types and leaf texts, without what formatting may add or
# drop (a trailing comma or semicolon, the list node around one item, the
# quotes of a string that are the same either way), and
# what lies between each two leaves. Each leaf knows the outermost literal
# it is in. Undef for a tree with parse errors: what the grammar did not
# understand, or made up, proves nothing.
sub _tokens($root, $text) {
  my (@shape, @leaves, $literal, $literals, %grouping);
  my @todo = ($root);
  while (defined(my $n = shift @todo)) {
    if (!ref $n) {
      $literal = undef if $n eq '';
      push @shape, $n if length $n; # the end of a node
      next;
    }
    return undef if $n->type eq 'ERROR' || $n->is_missing;
    # A leaf of no text is one the grammar made up, as `)` in `f(`
    return undef if !$n->child_count && $n->start_char == $n->end_char;
    if (!$n->child_count) {
      push @shape, \scalar @leaves;
      push @leaves, {
        type => $n->type,
        text => $n->text,
        from => $n->start_char,
        to => $n->end_char,
        literal => $literal,
        grouping => $grouping{$n->start_char},
      };
      next;
    }
    my $type = $n->type;
    if ($type eq 'quoted_word_list' && !$literal) {
      # Perl splits qw at whitespace (isSPACE): its words count, not the
      # whitespace around them, so each word and delimiter is a literal of
      # its own
      push @shape, "($type";
      for my $k ($n->child_nodes) {
        return undef
          if grep { $_->type eq 'ERROR' || $_->is_missing } $k, $k->child_nodes;
        my $from = $k->start_char;
        my @words =
          $k->type eq 'string_content'
            ? map { [$_->[0], $from + $_->[1]] } _words($k->text)
            : [$k->text, $from];
        for my $w (@words) {
          push @shape, \scalar @leaves;
          push @leaves, {
            type => $k->type,
            text => $w->[0],
            from => $w->[1],
            to => $w->[1] + length $w->[0],
            literal => ++$literals,
          };
        }
      }
      push @shape, ')';
      next;
    }
    # After a word, ' is the old package separator: STDOUT'a' is no string
    my $glued =
      @leaves &&
      $leaves[-1]{to} == $n->start_char &&
      $leaves[-1]{text} =~ /[\w:']\z/;
    my $value = $literal || $glued ? undef : _string_value($n);
    if (defined $value) {
      push @shape, '(string_literal', \scalar @leaves, ')';
      push @leaves, {
        type => 'string_literal',
        text => "'" . ($value =~ s/([\\'])/\\$1/gr) . "'",
        from => $n->start_char,
        to => $n->end_char,
        literal => ++$literals,
      };
      next;
    }
    my @grouping = $literal ? () : _grouping_parens($n);
    $grouping{$_->start_char} = 1 for @grouping;
    my $opens = !$literal && $LITERAL{$type};
    $literal = ++$literals if $opens;
    my $wrapper =
      $type eq 'list_expression' ||
      ($type eq 'parenthesized_expression' && @grouping);
    push @shape, "($type" if !$wrapper;
    unshift @todo, $n->child_nodes, $wrapper ? () : ')', $opens ? '' : ();
  }
  # A comma or semicolon as an operator, not as text a literal holds
  my $separator = sub ($leaf) {
    !$leaf->{literal} && $leaf->{type} =~ /\A[,;]\z/;
  };
  my %keep = map { $_ => 1 }
    grep {
      !$leaves[$_]{grouping} &&
        (!$separator->($leaves[$_]) ||
          ($_ < $#leaves && !$CLOSER{$leaves[$_ + 1]{type}}))
    }
    0 .. $#leaves;
  my @keep = sort { $a <=> $b } keys %keep;
  my @gaps;
  for my $k (1 .. $#keep) {
    # Without the separators and grouping parentheses dropped in between
    push @gaps,
      join '',
        map {
          my ($from, $to) = ($leaves[$_ - 1]{to}, $leaves[$_]{from});
          ($leaves[$_ - 1]{grouping} ? ' ' : '') .
            substr $text, $from, $to - $from;
        } $keep[$k - 1] + 1 .. $keep[$k];
  }
  return {
    shape => join(
      "\x1f",
      map { ref $_ ? ($keep{$$_} ? "=$leaves[$$_]{text}" : ()) : $_ } @shape,
    ),
    leaves => [@leaves[@keep]],
    gaps => \@gaps,
  };
}

my %RETURNED_CHAIN = map { $_ => 1 } qw(
  binary_expression equality_expression relational_expression
);
my %PLAIN_OPERAND =
  map { $_ => 1 } qw(scalar string_literal interpolated_string_literal);
my %ELEMENT =
  map { $_ => 1 } qw(hash_element_expression array_element_expression);

# The `(` and `)` of node $n that perl reads as grouping only, and that
# perlier adds or drops. Dropped, they still part the tokens beside them,
# as whitespace would.
sub _grouping_parens($n) {
  my $type = $n->type;
  return _returned_chain_parens($n) if $type eq 'parenthesized_expression';
  return _filetest_parens($n) if $type eq 'func1op_call_expression';
  return ();
}

# Around an operator chain that is all a `return` returns: return is no
# function to perl, `return ($a) . 1` returns $a . 1, so the grammar's tree
# tells. Not around `or`, which ends the value: `return $a or $b` is
# `(return $a) or $b`.
sub _returned_chain_parens($n) {
  my $return = $n->parent // return ();
  my @value = grep { $_->type ne 'comment' } $return->child_nodes;
  return () if $return->type ne 'return_expression' || @value != 2;
  my ($open, $inner, $close) = _in_parens($n->child_nodes);
  return $inner && $RETURNED_CHAIN{$inner->type} ? ($open, $close) : ();
}

# Around a filetest's operand: perl ignores them, `-f($y) . 'z'` is
# -f($y . 'z'), though the grammar reads (-f $y) . 'z'. Only around a plain
# operand, which reads the same with and without: `($y)[0]` is a slice.
sub _filetest_parens($n) {
  my ($op, @rest) = $n->child_nodes;
  return () if $op->type ne '-x';
  my ($open, $operand, $close) = _in_parens(@rest);
  return () if !$operand;
  my $base = $operand;
  $base = ($base->child_nodes)[0] while $ELEMENT{$base->type};
  return $PLAIN_OPERAND{$base->type} ||
    ($ELEMENT{$operand->type} && $base->type eq 'container_variable')
    ? ($open, $close)
    : ();
}

# `(`, the one expression between it and `)` besides comments, and `)`
sub _in_parens(@kids) {
  my ($open, $close) = (shift @kids, pop @kids);
  my @inner = grep { $_->type ne 'comment' } @kids;
  return ()
    if !$close || $open->type ne '(' || $close->type ne ')' || @inner != 1;
  return ($open, $inner[0], $close);
}

# Words and where they start; any character but perl's whitespace is part
# of one
sub _words($text) {
  my @words;
  push @words, [$1, $-[0]] while $text =~ /([^ \t\n\x0B\f\r]+)/g;
  return @words;
}

# The value of a quoted string where '...' and "..." may stand for each
# other: one in single quotes, or one in double quotes that interpolates and
# escapes nothing. Undef for any other.
sub _string_value($n) {
  my $type = $n->type;
  return undef if $type !~ /\A(?:interpolated_)?string_literal\z/;
  my $text = $n->text;
  return $1 =~ s/\\([\\'])/$1/gr
    if $type eq 'string_literal' && $text =~ /\A'((?:[^'\\]|\\.)*)'\z/s;
  return $1
    if $type eq 'interpolated_string_literal' && $text =~ /\A"([^\$\@\\"]*)"\z/;
  return undef;
}

sub _opaque_parts($root) {
  my %parts = (
    errors => 0,
    comment => [],
    pod => [],
    heredoc_content => [],
    # Whether each starts its line, where perl reads it
    'line directive' => [],
  );
  my @tokens;
  my @todo = ($root);
  while (my $n = shift @todo) {
    my $t = $n->type;
    $parts{errors}++ if $t eq 'ERROR' || $n->is_missing;
    push @{$parts{'line directive'}}, $n->start_column == 0 ? 1 : 0
      if $t eq 'comment' && Perlier::Format::Node::line_directive($n);
    push @tokens, $n->text if $t =~ /heredoc_token\z/;
    if (exists $parts{$t} && ref $parts{$t}) {
      # Line endings follow the file's first line; deparse checks those that
      # matter, in heredocs. Spaces ending a comment go, as in Prettier.
      my $text = $n->text =~ s/\r(?=\n|\z)//gr;
      $text =~ s/[ \t]+\z// if $t eq 'comment';
      push @{$parts{$t}}, $text;
      next;
    }
    unshift @todo, $n->child_nodes;
  }
  # The n-th body is the n-th token's
  my $bodies = $parts{heredoc_content};
  if (@tokens == @$bodies) {
    for my $i (grep { $tokens[$_] =~ /\A<<~/ } 0 .. $#tokens) {
      $bodies->[$i] = _indented_heredoc($bodies->[$i]) // $bodies->[$i];
    }
  }
  return \%parts;
}

# The string perl makes of a <<~ body (its lines without the terminator's
# indentation), marked as such; undef where perl would refuse it
sub _indented_heredoc($text) {
  my @lines = split /\n/, $text, -1;
  my ($cut, $end) = pop(@lines) =~ /\A([ \t]*)(.*)\z/s;
  return undef
    if grep { length($_) && substr($_, 0, length $cut) ne $cut } @lines;
  return join "\n",
    "<<~$end",
    map { length($_) ? substr $_, length $cut : '' } @lines;
}

# run3 waits like system: while perl runs, SIGINT and SIGQUIT are ignored
# here. A ^C kills that perl only, so pass its signal on to ourselves. A
# perl that crashes, as some do on `#!perl -s`, fails like any other.
my %STOP = do {
  my %number;
  @number{split ' ', $Config::Config{sig_name}} = split ' ',
    $Config::Config{sig_num};
  map { $_ => 1 } @number{qw(INT QUIT TERM HUP)};
};

sub _run(@args) {
  run3 @args;
  kill $? & 127, $$ if $STOP{$? & 127};
  return;
}

# The library paths, and the directory a module's package name says it lies
# under: Foo/Bar.pm with `package Foo::Bar` under `.`. Without it, perl
# would load the module's neighbours from wherever PERL5LIB has copies.
sub _inc($self, $bytes) {
  my @inc = @{$self->{inc} // []};
  return @inc if !defined $self->{file};
  my ($package) = $bytes =~ /^\s*package\s+([A-Za-z_]\w*(?:::\w+)*)/m;
  return @inc if !$package;
  my $path = File::Spec->rel2abs($self->{file});
  my $tail = '/' . ($package =~ s{::}{/}gr) . '.pm';
  return @inc if substr($path, - length $tail) ne $tail;
  my $root = substr($path, 0, - length $tail) || '/';
  return @inc if grep { File::Spec->rel2abs($_) eq $root } @inc;
  return (@inc, $root);
}

sub compiles($self, $bytes) {
  my @cmd = ($^X, (map { "-I$_" } $self->_inc($bytes)), '-c', '-');
  _run(\@cmd, \$bytes, \my $out, \my $err);
  return $? == 0;
}

# Both versions are compiled from stdin under one name, so __FILE__ and the
# subs B::Deparse picks by file agree. That name is the file's own path, and
# $0 too, so code that finds its way from there (FindBin, use lib
# dirname(__FILE__)) compiles as when run.
sub deparse($self, $bytes) {
  # B::Deparse lists stubs in hash order: make it the same for both runs
  local $ENV{PERL_HASH_SEED} = 0;
  local $ENV{PERL_PERTURB_KEYS} = 0;
  my $file = defined $self->{file} ? File::Spec->rel2abs($self->{file}) : undef;
  local $ENV{PERLIER_FILE} = $file // '';
  my $prelude = !defined $file
    ? ''
    : 'BEGIN { $0 = $ENV{PERLIER_FILE} }' .
      ($file =~ /["\n]/ ? "\n" : qq{\n#line 1 "$file"\n});
  my @cmd = ($^X, (map { "-I$_" } $self->_inc($bytes)), '-MO=Deparse,-p', '-');
  _run(\@cmd, \"$prelude$bytes", \my $dep, \my $err);
  return (!!0, $err =~ /\S/ ? $err : "perl exited with status @{[$? >> 8]}")
    if $?;
  # %^H keeps addresses: of a regex engine (`use re 'debug'`), of the subs
  # and hashes of charnames and autodie. They differ from run to run.
  $dep =~ s/(\$\^H\{'regcomp'\} = )'\d+'/$1'ADDRESS'/g;
  $dep =~
    s/(\$\^H\{'[^']*'\} = ')(?:[\w:]+=)?[A-Z]+\(0x[0-9a-f]+\)'/$1ADDRESS'/g;
  # So does a constant sub that returns a reference, as Object::Pad's META:
  # B::Deparse prints the reference as its address
  $dep =~ s/^(sub [\w:]+ \(\) \{ \(?\\)\d{6,}(?=\)? \}$)/${1}ADDRESS/mg;
  return (!!1, $dep);
}

1;

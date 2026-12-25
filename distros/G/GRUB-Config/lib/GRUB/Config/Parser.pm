package GRUB::Config::Parser;

use v5.38;

our $VERSION = '0.01';

sub parse {
    my ($class, $source) = @_;
    die "parse expects a configuration string\n" if !defined $source || ref $source;

    my $tokens = _lex($source);
    my $parser = bless {
        tokens => $tokens,
        pos    => 0,
        source => $source,
    }, 'GRUB::Config::Parser::_Parser';

    my $body = $parser->_parse_list({});
    $parser->_expect('EOF');

    return {
        type => 'script',
        body => $body,
    };
}

sub _lex {
    my ($source) = @_;
    my @tokens;
    my @here_docs;
    my $awaiting_here_doc_target;
    my $length = length $source;
    my ($i, $line, $column) = (0, 1, 1);

    my $peek = sub { $i < $length ? substr($source, $i, 1) : '' };
    my $advance = sub {
        my $char = substr($source, $i++, 1);
        if ($char eq "\n") {
            ++$line;
            $column = 1;
        } else {
            ++$column;
        }
        return $char;
    };
    my $emit = sub {
        my ($type, $text, $token_line, $token_column) = @_;
        push @tokens, {
            type   => $type,
            text   => $text,
            line   => $token_line,
            column => $token_column,
            offset => $i - length($text),
        };
    };
    my $emit_redirection = sub {
        my ($operator, $fd, $token_line, $token_column, $raw) = @_;
        my $token = {
            type     => 'REDIRECT',
            text     => $raw,
            operator => $operator,
            line     => $token_line,
            column   => $token_column,
        };
        $token->{fd} = 0 + $fd if defined $fd;
        push @tokens, $token;
        if ($operator eq '<<' || $operator eq '<<-') {
            push @here_docs, {
                token    => $token,
                operator => $operator,
                line     => $token_line,
                column   => $token_column,
            };
            $awaiting_here_doc_target = $here_docs[-1];
        }
    };
    my $consume_substitution;
    $consume_substitution = sub {
        my ($token_line, $token_column) = @_;
        $advance->() for 1 .. 2;
        my $depth = 1;
        my $quote;
        while ($i < $length) {
            my $c = $peek->();
            if (defined($quote) && $quote eq "'") {
                undef $quote if $c eq "'";
                $advance->();
                next;
            }
            if ($c eq '\\') {
                $advance->();
                die "Unterminated command substitution at line $token_line, column $token_column\n"
                    if $i >= $length;
                $advance->();
                next;
            }
            if (substr($source, $i, 2) eq '$(') {
                $consume_substitution->($token_line, $token_column);
                next;
            }
            if (defined $quote) {
                undef $quote if $c eq '"';
                $advance->();
                next;
            }
            if ($c eq '#' && ($i == 0 || substr($source, $i - 1, 1) =~ /[\s;|&(]/)) {
                $advance->() while $i < $length && $peek->() ne "\n";
                next;
            }
            if ($c eq "'" || $c eq '"') {
                $quote = $c;
            } elsif ($c eq '(') {
                ++$depth;
            } elsif ($c eq ')') {
                --$depth;
                $advance->();
                return if !$depth;
                next;
            }
            $advance->();
        }
        die "Unterminated command substitution at line $token_line, column $token_column\n";
    };

    while ($i < $length) {
        my $char = $peek->();
        if ($char eq ' ' || $char eq "\t" || $char eq "\r") {
            $advance->();
            next;
        }

        my ($token_line, $token_column) = ($line, $column);
        if ($char eq "\n") {
            $advance->();
            $emit->('NL', "\n", $token_line, $token_column);
            if (@here_docs) {
                my $delimiter_had_newline = 0;
                for my $here_doc (@here_docs) {
                    die "Missing here-document delimiter at line $token_line, column $token_column\n"
                        if !defined $here_doc->{delimiter};
                    my $content = '';
                    my $found = 0;
                    while ($i < $length) {
                        my $body_line = '';
                        $body_line .= $advance->() while $i < $length && $peek->() ne "\n";
                        my $has_newline = $i < $length;
                        $advance->() if $has_newline;
                        my $compare = $body_line;
                        $compare =~ s/\n\z//;
                        $compare =~ s/^\t+// if $here_doc->{operator} eq '<<-';
                        if ($compare eq $here_doc->{delimiter}) {
                            $found = 1;
                            $delimiter_had_newline = $has_newline;
                            last;
                        }
                        if ($here_doc->{operator} eq '<<-') {
                            $body_line =~ s/^\t+//;
                        }
                        $content .= $body_line;
                        $content .= "\n" if $has_newline;
                    }
                    die "Unterminated here-document at line $here_doc->{line}, column $here_doc->{column}\n"
                        if !$found;
                    $here_doc->{token}{here_doc_content} = $content;
                }
                @here_docs = ();
                if ($delimiter_had_newline) {
                    $emit->('NL', "\n", $line - 1, 1);
                }
            }
            next;
        }
        if ($char eq '#') {
            $advance->() while $i < $length && $peek->() ne "\n";
            next;
        }

        my $remaining = substr($source, $i);
        if ($remaining =~ /\A(\d+)(<<<|<<-|<<|&>>|&>|>>|>&|<&|<>|>\||>|<)/) {
            my ($fd, $operator) = ($1, $2);
            my $raw = "$fd$operator";
            $advance->() for 1 .. length $raw;
            $emit_redirection->($operator, $fd, $token_line, $token_column, $raw);
            next;
        }

        my $three = substr($source, $i, 3);
        if ($three eq ';;&') {
            $advance->() for 1 .. 3;
            $emit->('CASE_END', $three, $token_line, $token_column);
            next;
        }
        my $two = substr($source, $i, 2);
        my %operators = (
            '&&' => 'AND',
            '||' => 'OR',
            ';;' => 'CASE_END',
            ';&' => 'CASE_END',
        );
        if ($remaining =~ /\A(<<<|<<-|<<|>>|>&|<&|<>|>\||>|<|&>>|&>)/) {
            my $operator = $1;
            $advance->() for 1 .. length $operator;
            $emit_redirection->($operator, undef, $token_line, $token_column, $operator);
            next;
        }
        if (exists $operators{$two}) {
            $advance->();
            $advance->();
            $emit->($operators{$two}, $two, $token_line, $token_column);
            next;
        }

        my %single = (
            ';' => 'SEMI',
            '{' => 'LBRACE',
            '}' => 'RBRACE',
            '|' => 'PIPE',
        );
        if ($char eq '>' || $char eq '<') {
            my $operator = $char;
            $advance->();
            $operator .= $advance->() if $peek->() eq $char;
            $emit->('REDIRECT', $operator, $token_line, $token_column);
            next;
        }
        if (exists $single{$char}) {
            $advance->();
            $emit->($single{$char}, $char, $token_line, $token_column);
            next;
        }

        my ($quote, $brace_depth, $escaped) = (undef, 0, 0);
        my $start = $i;
        my @expansions;
        while ($i < $length) {
            $char = $peek->();
            if ($escaped) {
                $advance->();
                $escaped = 0;
                next;
            }
            if ($char eq '\\') {
                $advance->();
                $escaped = 1;
                next;
            }

            if (!defined($quote) && substr($source, $i, 2) eq '$"') {
                $advance->();
                $advance->();
                $quote = 'i18n';
                next;
            }
            if (defined($quote) && $quote eq 'i18n') {
                undef $quote if $char eq '"';
                $advance->();
                next;
            }

            if (substr($source, $i, 3) eq '$((' && (!defined($quote) || $quote eq '"')) {
                my $expansion_start = $i;
                my $expression_start = $i + 3;
                $advance->() for 1 .. 3;
                my $depth = 2;
                my $expression_quote;
                my $expression_escaped = 0;
                while ($i < $length && $depth > 0) {
                    my $expression_char = $peek->();
                    if ($expression_escaped) {
                        $advance->();
                        $expression_escaped = 0;
                        next;
                    }
                    if ($expression_char eq '\\') {
                        $advance->();
                        $expression_escaped = 1;
                        next;
                    }
                    if (defined $expression_quote) {
                        undef $expression_quote if $expression_char eq $expression_quote;
                        $advance->();
                        next;
                    }
                    if ($expression_char eq "'" || $expression_char eq '"') {
                        $expression_quote = $expression_char;
                    } elsif ($expression_char eq '(') {
                        ++$depth;
                    } elsif ($expression_char eq ')') {
                        --$depth;
                    }
                    $advance->();
                }
                die "Unterminated arithmetic expansion at line $token_line, column $token_column\n"
                    if $depth;
                push @expansions, {
                    type       => 'arithmetic_expression',
                    start      => $expansion_start - $start,
                    length     => $i - $expression_start - 2,
                    expression => substr($source, $expression_start, $i - $expression_start - 2),
                };
                next;
            }

            if (substr($source, $i, 2) eq '$(' && (!defined($quote) || $quote eq '"')) {
                my $expansion_start = $i;
                $consume_substitution->($token_line, $token_column);
                push @expansions, {
                    type   => 'command_substitution',
                    start  => $expansion_start - $start,
                    length => $i - $expansion_start,
                    source => substr($source, $expansion_start + 2, $i - $expansion_start - 3),
                };
                next;
            }

            if (defined $quote) {
                if ($char eq $quote) {
                    $advance->();
                    undef $quote;
                    next;
                }
                if ($quote eq '"' && substr($source, $i, 2) eq '${') {
                    $advance->();
                    $advance->();
                    ++$brace_depth;
                    next;
                }
                if ($char eq '}' && $brace_depth) {
                    --$brace_depth;
                } elsif ($char eq '"' && $quote eq '"') {
                    undef $quote;
                }
                $advance->();
                next;
            }

            if ($char eq "'" || $char eq '"') {
                $quote = $char;
                $advance->();
                next;
            }
            if (substr($source, $i, 2) eq '${') {
                $advance->();
                $advance->();
                ++$brace_depth;
                next;
            }
            if ($char eq '}' && $brace_depth) {
                --$brace_depth;
                $advance->();
                next;
            }

            last if !$brace_depth
                && ($char =~ /[ \t\r\n;{}|&<>]/);
            $advance->();
        }

        die "Unterminated quoted word at line $token_line, column $token_column\n"
            if defined $quote;
        die "Unterminated expansion at line $token_line, column $token_column\n"
            if $brace_depth;
        die "Unexpected character at line $line, column $column\n"
            if $i == $start;

        my $word = {
            type   => 'WORD',
            text   => substr($source, $start, $i - $start),
            line   => $token_line,
            column => $token_column,
        };
        $word->{expansions} = \@expansions if @expansions;
        push @tokens, $word;
        if ($awaiting_here_doc_target) {
            $awaiting_here_doc_target->{delimiter} = _here_doc_delimiter($word->{text});
            undef $awaiting_here_doc_target;
        }
    }

    push @tokens, {
        type   => 'EOF',
        text   => '',
        line   => $line,
        column => $column,
    };
    return \@tokens;
}

sub _here_doc_delimiter {
    my ($raw) = @_;
    die "Dynamic here-document delimiters are not supported\n"
        if $raw !~ /['"]/ && $raw =~ /(?<!\\)\$/;
    $raw =~ s/\\(.)/$1/gs;
    $raw =~ s/'([^']*)'/$1/gs;
    $raw =~ s/"([^"]*)"/$1/gs;
    return $raw;
}

package GRUB::Config::Parser::_Parser;

sub _token {
    my ($self, $offset) = @_;
    return $self->{tokens}[ $self->{pos} + ($offset || 0) ];
}

sub _is {
    my ($self, $type, $text) = @_;
    my $token = $self->_token;
    return 0 if $token->{type} ne $type;
    return !defined($text) || $token->{text} eq $text;
}

sub _bare_word {
    my ($self) = @_;
    my $token = $self->_token;
    return $token->{type} eq 'WORD' && $token->{text} !~ /['"]/;
}

sub _keyword {
    my ($self, $word) = @_;
    return $self->_bare_word && $self->_token->{text} eq $word;
}

sub _take {
    my ($self) = @_;
    return $self->{tokens}[ $self->{pos}++ ];
}

sub _expect {
    my ($self, $type, $text) = @_;
    return $self->_take if $self->_is($type, $text);
    my $token = $self->_token;
    my $expected = defined($text) ? "$type '$text'" : $type;
    die "Expected $expected at line $token->{line}, column $token->{column}; "
      . "found $token->{type} '$token->{text}'\n";
}

sub _parse_list {
    my ($self, $stops) = @_;
    my @items;
    my @units;
    my $unit_start = 0;

    while (1) {
        while ($self->_is('NL') || $self->_is('SEMI')) {
            my $separator = $self->_take->{text};
            push @units, { start => $unit_start, end => scalar @items } if $separator eq "\n";
        }
        last if $self->_is('EOF') || $self->_is('RBRACE');
        last if $self->_at_stop($stops);

        my $statement = $self->_parse_and_or;
        my @separators;
        push @separators, $self->_take->{text}
            while $self->_is('NL') || $self->_is('SEMI');

        push @items, {
            statement  => $statement,
            separators => \@separators,
        };
        for my $separator (@separators) {
            next if $separator ne "\n";
            push @units, { start => $unit_start, end => scalar @items };
            $unit_start = scalar @items;
        }

        last if $self->_is('EOF') || $self->_is('RBRACE');
        last if $self->_at_stop($stops);
        if (!@separators) {
            my $token = $self->_token;
            die "Expected a command separator at line $token->{line}, column $token->{column}\n";
        }
    }

    push @units, { start => $unit_start, end => scalar @items } if $unit_start < @items;
    return {
        type  => 'list',
        items => \@items,
        units => \@units,
    };
}

sub _parse_and_or {
    my ($self) = @_;
    my $first = $self->_parse_pipeline;
    my @rest;

    while ($self->_is('AND') || $self->_is('OR')) {
        my $operator = $self->_take->{text};
        $self->_take while $self->_is('NL');
        push @rest, {
            operator => $operator,
            pipeline => $self->_parse_pipeline,
        };
    }

    return @rest
        ? { type => 'and_or', first => $first, rest => \@rest }
        : $first;
}

sub _parse_pipeline {
    my ($self) = @_;
    my @commands = ($self->_parse_statement);

    while ($self->_is('PIPE')) {
        $self->_take;
        $self->_take while $self->_is('NL');
        push @commands, $self->_parse_statement;
    }

    return @commands > 1
        ? { type => 'pipeline', commands => \@commands }
        : $commands[0];
}

sub _at_stop {
    my ($self, $stops) = @_;
    my $token = $self->_token;
    return 1 if $stops->{"type:$token->{type}"};
    return $self->_bare_word && $stops->{ $token->{text} };
}

sub _parse_statement {
    my ($self) = @_;
    if ($self->_keyword('if')) {
        return $self->_parse_if;
    }
    if ($self->_keyword('for')) {
        return $self->_parse_for;
    }
    if ($self->_keyword('while') || $self->_keyword('until')) {
        return $self->_parse_while;
    }
    if ($self->_keyword('function')) {
        return $self->_parse_function;
    }
    if ($self->_keyword('case')) {
        return $self->_parse_case;
    }
    if ($self->_is('LBRACE')) {
        return $self->_parse_block;
    }
    return $self->_parse_command;
}

sub _case_close {
    my ($token) = @_;
    my $raw = $token->{text};
    my %expansions = map {
        $_->{start} => ($_->{type} eq 'arithmetic_expression' ? $_->{length} + 5 : $_->{length})
    } @{ $token->{expansions} || [] };
    my $quote = '';
    for (my $i = 0; $i < length $raw; ++$i) {
        my $c = substr($raw, $i, 1);
        if ($quote eq "'") {
            $quote = '' if $c eq "'";
            next;
        }
        if ($c eq '\\') { ++$i; next }
        if (exists $expansions{$i}) { $i += $expansions{$i} - 1; next }
        if ($c eq "'" && !$quote) { $quote = "'"; next }
        if ($c eq '"') { $quote = $quote eq '"' ? '' : '"'; next }
        return $i if !$quote && $c eq ')';
    }
    return;
}

sub _parse_case {
    my ($self) = @_;
    $self->_expect('WORD', 'case');
    my $value = $self->_expect('WORD');
    $self->_expect('WORD', 'in');
    $self->_take while $self->_is('NL') || $self->_is('SEMI');
    my @arms;

    while (!$self->_keyword('esac')) {
        $self->_take while $self->_is('NL') || $self->_is('SEMI');
        last if $self->_keyword('esac');
        my @pattern;
        while (1) {
            my $token = $self->_token;
            die "Expected a case pattern at line $token->{line}, column $token->{column}\n"
                if $token->{type} eq 'EOF' || $token->{type} eq 'CASE_END';
            my $close = $token->{type} eq 'WORD' ? _case_close($token) : undef;
            if (defined $close) {
                $self->_take;
                my $before = substr($token->{text}, 0, $close);
                my $after = substr($token->{text}, $close + 1);
                push @pattern, $before if length $before;
                if (length $after) {
                    my $tokens = GRUB::Config::Parser::_lex($after);
                    pop @$tokens;
                    for my $item (@$tokens) {
                        $item->{column} += $token->{column} + $close
                            if $item->{line} == 1;
                        $item->{line} += $token->{line} - 1;
                    }
                    splice $self->{tokens}->@*, $self->{pos}, 0, @$tokens;
                }
                last;
            }
            push @pattern, $self->_take->{text};
        }
        if (@pattern && $pattern[0] =~ s/^\(//) {
            shift @pattern if $pattern[0] eq '';
            unshift @pattern, '(';
        }
        my $body = $self->_parse_list({ 'type:CASE_END' => 1, esac => 1 });
        my $terminator = $self->_take->{text} if $self->_is('CASE_END');
        push @arms, {
            patterns   => \@pattern,
            body       => $body,
            terminator => $terminator,
        };
    }

    $self->_expect('WORD', 'esac');
    return {
        type  => 'case',
        value => $value->{text},
        arms  => \@arms,
    };
}

sub _parse_if {
    my ($self) = @_;
    $self->_expect('WORD', 'if');
    my @clauses;

    while (1) {
        my $condition = $self->_parse_list({ then => 1 });
        $self->_expect('WORD', 'then');
        my $body = $self->_parse_list({ elif => 1, else => 1, fi => 1 });
        push @clauses, {
            condition => $condition,
            body      => $body,
        };
        last if !$self->_keyword('elif');
        $self->_take;
    }

    my $else_body;
    if ($self->_keyword('else')) {
        $self->_take;
        $else_body = $self->_parse_list({ fi => 1 });
    }
    $self->_expect('WORD', 'fi');

    return {
        type       => 'if',
        clauses    => \@clauses,
        else_body  => $else_body,
    };
}

sub _parse_for {
    my ($self) = @_;
    $self->_expect('WORD', 'for');
    my $variable = $self->_expect('WORD')->{text};
    my @words;
    my $explicit_in = 0;

    if ($self->_keyword('in')) {
        $explicit_in = 1;
        $self->_take;
        push @words, $self->_take->{text} while $self->_is('WORD');
    }
    $self->_take while $self->_is('NL') || $self->_is('SEMI');
    $self->_expect('WORD', 'do');
    my $body = $self->_parse_list({ done => 1 });
    $self->_expect('WORD', 'done');

    return {
        type     => 'for',
        variable => $variable,
        explicit_in => $explicit_in,
        words    => \@words,
        body     => $body,
    };
}

sub _parse_while {
    my ($self) = @_;
    my $kind = $self->_take->{text};
    my $condition = $self->_parse_list({ do => 1 });
    $self->_expect('WORD', 'do');
    my $body = $self->_parse_list({ done => 1 });
    $self->_expect('WORD', 'done');

    return {
        type      => $kind,
        condition => $condition,
        body      => $body,
    };
}

sub _parse_function {
    my ($self) = @_;
    $self->_expect('WORD', 'function');
    my $name = $self->_expect('WORD')->{text};
    $self->_take while $self->_is('NL');
    my $body = $self->_parse_block;
    return {
        type => 'function',
        name => $name,
        body => $body->{body},
    };
}

sub _parse_block {
    my ($self) = @_;
    $self->_expect('LBRACE');
    my $body = $self->_parse_list({});
    $self->_expect('RBRACE');
    return {
        type => 'block',
        body => $body,
    };
}

sub _parse_command {
    my ($self) = @_;
    my @words;
    my @word_nodes;
    my @redirections;
    my @arguments;
    my @argument_nodes;
    my @prefix_redirections;
    while ($self->_is('WORD') || $self->_is('REDIRECT')) {
        if ($self->_is('REDIRECT')) {
            my $operator = $self->_take;
            my $target = $self->_expect('WORD');
            my $redirect = {
                type     => 'redirection',
                operator => $operator->{operator},
                target   => $target->{text},
            };
            $redirect->{fd} = $operator->{fd} if defined $operator->{fd};
            $redirect->{here_doc_content} = $operator->{here_doc_content}
                if exists $operator->{here_doc_content};
            push @redirections, $redirect;
            if (@words) {
                push @arguments, $redirect;
                push @argument_nodes, $redirect;
            } else {
                push @prefix_redirections, $redirect;
            }
            next;
        }
        my $word = $self->_take;
        if (@words) {
            push @arguments, $word->{text};
            push @argument_nodes, _word_node($word);
        }
        push @words, $word->{text};
        push @word_nodes, _word_node($word);
    }
    if (!@words) {
        my $token = $self->_token;
        die "Expected a command at line $token->{line}, column $token->{column}\n";
    }

    my $name = $words[0];
    if ($name eq 'menuentry' || $name eq 'submenu') {
        die "Menu-header redirections are not supported\n" if @redirections;
        my $body = $self->_is('LBRACE') ? $self->_parse_block : undef;
        return {
            type   => $name,
            header => \@words,
            word_nodes => \@word_nodes,
            body   => $body ? $body->{body} : undef,
        };
    }

    my $block;
    if ($self->_is('LBRACE')) {
        my $start = $self->_token->{offset};
        my $parsed = $self->_parse_block;
        my $end = $self->{tokens}[$self->{pos} - 1]{offset} + 1;
        $block = { source => substr($self->{source}, $start, $end - $start), body => $parsed->{body} };
    }

    return {
        type               => ($name eq 'break' || $name eq 'continue') ? $name : 'command',
        name               => $name,
        arguments          => \@arguments,
        argument_nodes     => \@argument_nodes,
        prefix_redirections => \@prefix_redirections,
        words              => \@words,
        word_nodes         => \@word_nodes,
        redirections       => \@redirections,
        (defined($block) ? (block => $block) : ()),
    };
}

sub _word_node {
    my ($token) = @_;
    my $raw = $token->{text};
    my @expressions = @{ $token->{expansions} || [] };
    my @parts;
    my $offset = 0;
    for my $expression (@expressions) {
        push @parts, {
            type => 'text',
            raw  => substr($raw, $offset, $expression->{start} - $offset),
        } if $expression->{start} > $offset;
        if ($expression->{type} eq 'arithmetic_expression') {
            push @parts, {
                type       => 'arithmetic_expression',
                expression => $expression->{expression},
            };
            $offset = $expression->{start} + $expression->{length} + 5;
        } else {
            push @parts, {
                type   => 'command_substitution',
                source => $expression->{source},
            };
            $offset = $expression->{start} + $expression->{length};
        }
    }
    push @parts, {
        type => 'text',
        raw  => substr($raw, $offset),
    } if $offset < length $raw || !@parts;

    return {
        type  => 'word',
        raw   => $raw,
        parts => \@parts,
    };
}

1;

__END__

=head1 NAME

GRUB::Config::Parser - parse GRUB configuration text into a syntax tree

=head1 VERSION

version 0.0.3

=head1 SYNOPSIS

    use GRUB::Config::Parser;

    my $ast = GRUB::Config::Parser->parse($config_text);

=head1 DESCRIPTION

Requires Perl 5.38 or newer.

This module parses configuration text into an abstract syntax tree (AST). It
does not execute commands, expand variables, read files, or interact with GRUB.
In particular, C<source> is returned as an ordinary C<command> node; callers
that want included configuration must read and parse it themselves.

The parser recognizes command lists, simple commands, redirections, here-doc
bodies, brace blocks, C<if>, C<elif>, C<else>, C<for>, C<while>, C<until>,
C<case>, function definitions, and C<menuentry> and C<submenu> blocks. It
retains each word in its original spelling, including quotes and escapes.

The implementation follows the shell-like syntax documented in the GNU GRUB
manual and the upstream parser grammar and lexer (C<grub-core/script/parser.y>
and C<grub-core/script/yylex.l>). It is not a complete implementation of either.

=head1 AST

All nodes are unblessed hash references. The root has this shape:

    {
        type => "script",
        body => { type => "list", items => [...] },
    }

C<list> nodes contain C<items>; each item is a hash with C<statement> (a
statement node) and C<separators> (the list separators following it, C<;> or
newline). Lists also contain C<units>, an array of C<{ start, end }> half-open
item-index ranges. The compiler uses these boundaries for the script and menu
bodies; nested lists retain their grouping without implying independent parsing.
Blank and comment-only lines yield empty ranges; a GRUB loader may skip comments
before invoking its parser.
C<&&> and C<||> are represented by C<and_or> nodes, and pipelines
by C<pipeline> nodes. Command nodes have a separate C<name> and an ordered
C<arguments> array containing raw word strings and redirection nodes. They
also provide C<argument_nodes>, positionally corresponding to C<arguments>
but retaining parsed word structure. C<words> and C<redirections> are
convenience arrays; C<word_nodes> describes each command word, including its
name.

Statement nodes are:

=over 4

=item * C<{ type =E<gt> "command", name =E<gt> RAW_WORD, arguments =E<gt> [ ARGUMENT, ... ] }>

A simple command. C<name> is its command word. C<arguments> contains subsequent
raw word strings and redirection nodes in source order. For example,
C<echo first >out second> has name C<echo> and arguments
C<["first", REDIRECTION, "second"]>. A redirection node has the form
C<{ type =E<gt> "redirection", operator =E<gt> OP, target =E<gt> RAW_WORD }>,
with optional numeric C<fd> when specified explicitly; here-doc redirects also
have C<here_doc_content>, containing literal body text. Redirects before the
command word are held in C<prefix_redirections>. For example,
C<source /etc/grub.d/custom.cfg> has name C<source> and one string argument;
the file is not opened. C<argument_nodes> has the same number and order of
elements as C<arguments>, but word strings are represented there as C<word>
nodes, preserving arithmetic-expression and command-substitution parts. C<words> retains the full
command word list, while C<redirections> contains all redirection nodes in
source order.

=item * C<{ type =E<gt> "break"|"continue", name =E<gt> RAW_WORD, arguments =E<gt> [ ARGUMENT, ... ] }>

Literal, unquoted C<break> and C<continue> command names produce specialized
nodes with the same word and redirection fields as a command node. Arguments
remain unevaluated, including an optional loop count. Quoted or dynamically
formed names remain ordinary command nodes.

=item * C<{ type =E<gt> "pipeline", commands =E<gt> [ STATEMENT, ... ] }>

A pipeline with two or more commands, in pipeline order. A statement that is
not part of a pipeline remains unwrapped.

=item * C<{ type =E<gt> "and_or", first =E<gt> STATEMENT, rest =E<gt> [ { operator =E<gt> "&&"|"||", pipeline =E<gt> STATEMENT }, ... ] }>

An ordered, left-associative chain of conditional commands. Each right-hand
operand is a pipeline or a single statement. The first operand is likewise a
pipeline or statement.

=item * C<{ type =E<gt> "case", value =E<gt> RAW_WORD, arms =E<gt> [...] }>

Each arm has C<patterns> (raw pattern tokens), C<body> (a list node), and
C<terminator> (C<;;>, C<;&>, C<;;&>, or C<undef> for an unterminated final
arm). Pattern matching syntax is retained, not interpreted.

=item * C<{ type =E<gt> "word", raw =E<gt> RAW_WORD, parts =E<gt> [...] }>

Each word node retains its full spelling. Its C<parts> contain text nodes
(C<{ type =E<gt> "text", raw =E<gt> TEXT }>), opaque arithmetic nodes
(C<{ type =E<gt> "arithmetic_expression", expression =E<gt> SOURCE }>),
and opaque command substitutions
(C<{ type =E<gt> "command_substitution", source =E<gt> SOURCE }>).
C<source> is the text inside C<$(...)>, without its delimiters. Nested
substitutions remain within that source; they are not parsed or executed.
Device-qualified paths such as C<(hd0,gpt1)/vmlinuz> are retained as word text.
Other AST positions, including C<for> words, C<case> patterns and selectors,
and redirection targets, retain raw word strings rather than word nodes.

=item * C<{ type =E<gt> "block", body =E<gt> LIST }>

A standalone brace-delimited block.

=item * Command C<block> argument

A command may include C<block =E<gt> { source =E<gt> STRING, body =E<gt> LIST }>.
The source includes the original braces and the body is a parsed list. It is
an argument to the command rather than a standalone block to execute.

=item * C<{ type =E<gt> "menuentry"|"submenu", header =E<gt> [ RAW_WORD, ... ], body =E<gt> LIST }>

A menu or submenu declaration. C<header> includes the declaration word and
its arguments, but not the opening brace.

=item * C<{ type =E<gt> "if", clauses =E<gt> [ { condition =E<gt> LIST, body =E<gt> LIST }, ... ], else_body =E<gt> LIST|undef }>

The clauses contain the initial C<if> and any C<elif> branches.

=item * C<{ type =E<gt> "for", variable =E<gt> RAW_WORD, words =E<gt> [ RAW_WORD, ... ], body =E<gt> LIST }>

C<explicit_in> is 1 for an explicit C<in> clause (including an empty list) and
0 for implicit iteration over positional arguments.

=item * C<{ type =E<gt> "while"|"until", condition =E<gt> LIST, body =E<gt> LIST }>

=item * C<{ type =E<gt> "function", name =E<gt> RAW_WORD, body =E<gt> LIST }>

=back

The AST is syntactic, not an execution plan. In particular, words are not
unquoted or expanded, and control operators are represented but not evaluated.
An exclamation mark is a word; its command-modifier meaning is resolved after
expansion by the runtime.
Parse errors are reported by C<die> with a line and column.

=head1 CAVEATS

=over 4

=item *

GRUB's language is defined by its implementation and manuals rather than a
stable, complete standalone grammar. This module implements a deliberately
limited grammar, not every construct accepted by every GRUB version.

=item *

The parser does not implement legacy C<name() { ... }> function syntax.

=item *

Variable substitutions remain raw word text. Command substitutions C<$(...)>
and arithmetic expansions C<$((...))> are represented as opaque nodes; their
internal grammar is not validated or executed. Device-prefix recognition covers
parenthesized device names immediately followed by C</>; other device forms
are not generally supported. The substitution delimiter scanner does not parse
the embedded language and may not correctly delimit constructs such as case
patterns or here-documents inside a substitution.

=item *

Here-document bodies are captured using literal, quote-removed delimiters;
tab-indented bodies are supported for C<<- >>. Dynamic delimiters are rejected
because determining their value would require evaluation. The body is retained
as text and never interpreted or executed.

=item *

Common redirection forms, including numeric file descriptors, are represented
in the command AST. Their targets are not opened and no input or output is
redirected. The parser does not model every GRUB-version-specific redirection
form.
Menu-header redirections are rejected because their semantics are not yet
represented by menu declaration nodes.

=item *

Only C<menuentry> and C<submenu> declarations are recognized as named
menu-block nodes. Other GRUB commands or modules that define additional syntax
are not interpreted.

=item *

Parsing does not establish that a configuration is valid for GRUB or determine
what it would do. Use GRUB's own tools to validate configurations; do not treat
this AST as a prediction of the selected boot entry.

=back

=cut

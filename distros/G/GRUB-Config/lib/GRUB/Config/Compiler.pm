package GRUB::Config::Compiler;

use v5.38;
use Storable qw(dclone);
use GRUB::Config::Translation;

our $VERSION = '0.01';

my %OP = (
    HALT => 0, COMMAND => 1, JUMP => 2, JUMP_SUCCESS => 3,
    JUMP_FAILURE => 4, SET_STATUS => 5, NOT_STATUS => 6,
    REGISTER_FUNCTION => 7, RETURN => 8, REGISTER_MENU => 9,
    ITER_INIT => 10, ITER_NEXT => 11, EXPAND_ONE => 12,
    CASE_NO_MATCH => 13, CLEAR_SLOT => 14,
    SAVE_STATUS => 16, RESTORE_STATUS => 17,
    LOOP_ENTER => 18, LOOP_LEAVE => 19, LOOP_CONTROL => 20,
    JUMP_RETURN => 21,
);

sub compile {
    my ($class, $ast) = @_;
    my $self = bless {
        program => {
            format => 'GRUB-IR', version => 5, entry => 0, slots => 0,
            constants => [], code => [], source_map => [], parse_units => [],
        },
        deferred => [],
        ranges => [],
    }, $class;
    $self->_node($ast, 'script', '$');
    $self->_unit_list($ast->{body}, '$.body');
    $self->{main_end} = $self->_emit('HALT', '$');

    for (my $i = 0; $i < $self->{deferred}->@*; ++$i) {
        my ($record, $key, $body, $path, $unit_body) = $self->{deferred}[$i]->@*;
        $record->{$key} = $self->_address;
        if ($unit_body) {
            $self->_unit_list($body, $path);
        } elsif ($body->{type} eq 'list') {
            $self->_list($body, $path);
        } else {
            $self->_statement($body, $path);
        }
        my $end = $self->_emit('RETURN', $path);
        push $self->{ranges}->@*, [$record->{$key}, $end];
    }
    $self->_validate;
    my (%seen, @messages);
    _collect_messages($self->{program}{constants}, \%seen, \@messages);
    $self->{program}{translatable_strings} = \@messages;
    return $self->{program};
}

sub _collect_messages {
    my ($value, $seen, $messages) = @_;
    if (ref($value) eq 'ARRAY') {
        _collect_messages($_, $seen, $messages) for @$value;
    } elsif (ref($value) eq 'HASH') {
        if (($value->{type} // '') eq 'word' && defined $value->{raw}) {
            for my $item (GRUB::Config::Translation::messages_in_word($value->{raw})) {
                push @$messages, $item->{message} if !$seen->{ $item->{message} }++;
            }
        } else {
            _collect_messages($value->{$_}, $seen, $messages) for sort keys %$value;
        }
    }
}

sub _error {
    my ($self, $path, $message) = @_;
    die "$path: $message\n";
}

sub _node {
    my ($self, $node, $type, $path) = @_;
    $self->_error($path, "expected $type node")
        if ref($node) ne 'HASH' || !defined($node->{type}) || $node->{type} ne $type;
}

sub _array {
    my ($self, $value, $path) = @_;
    $self->_error($path, 'expected array') if ref($value) ne 'ARRAY';
    return $value;
}

sub _string {
    my ($self, $value, $path) = @_;
    $self->_error($path, 'expected string') if !defined($value) || ref($value);
    return $value;
}

sub _address { scalar $_[0]{program}{code}->@* }

sub _emit {
    my ($self, $op, $path, @operands) = @_;
    my $address = $self->_address;
    push $self->{program}{code}->@*, [$OP{$op}, @operands];
    push $self->{program}{source_map}->@*, { ast_path => $path };
    return $address;
}

sub _patch {
    my ($self, $address, $target) = @_;
    $self->{program}{code}[$address][-1] = $target;
}

sub _constant {
    my ($self, $value) = @_;
    my $index = $self->{program}{constants}->@*;
    push $self->{program}{constants}->@*, ref($value) ? dclone($value) : $value;
    return $index;
}

sub _slot { $_[0]{program}{slots}++ }

sub _unit_list {
    my ($self, $list, $path) = @_;
    $self->_node($list, 'list', $path);
    my $items = $self->_array($list->{items}, "$path.items");
    my $units = $self->_array($list->{units}, "$path.units");
    my $next = 0;
    for my $unit ($units->@*) {
        $self->_error("$path.units", 'invalid unit boundaries')
            if ref($unit) ne 'HASH' || !defined($unit->{start}) || !defined($unit->{end})
                || ref($unit->{start}) || ref($unit->{end})
                || $unit->{start} !~ /\A(?:0|[1-9][0-9]*)\z/
                || $unit->{end} !~ /\A(?:0|[1-9][0-9]*)\z/
                || $unit->{start} != $next || $unit->{end} < $next || $unit->{end} > @$items;
        $next = $unit->{end};
    }
    $self->_error("$path.units", 'unit boundaries do not cover list') if $next != @$items;
    if (!@$items) {
        my $start = $self->_address;
        push $self->{program}{parse_units}->@*, map { { start => $start, end => $start } } @$units;
        $self->_emit('SET_STATUS', $path, 0);
        push $self->{program}{parse_units}->@*, { start => $start, end => $self->_address };
        return;
    }
    for my $unit ($units->@*) {
        my $start = $self->_address;
        my @returns;
        if ($unit->{start} == $unit->{end}) {
            push $self->{program}{parse_units}->@*, { start => $start, end => $start };
            next;
        }
        my @indices = $unit->{start} .. $unit->{end} - 1;
        my @functions = grep {
            ref($items->[$_]) eq 'HASH' && ref($items->[$_]{statement}) eq 'HASH'
                && ($items->[$_]{statement}{type} // '') eq 'function'
        } @indices;
        if (@functions) {
            my $slot = $self->_slot;
            $self->_emit('SAVE_STATUS', $path, $slot);
            $self->_statement($items->[$_]{statement}, "$path.items[$_].statement") for @functions;
            $self->_emit('RESTORE_STATUS', $path, $slot);
            $self->_emit('CLEAR_SLOT', $path, $slot);
        }
        for my $i (@indices) {
            my $item = $items->[$i];
            my $where = "$path.items[$i]";
            $self->_error($where, 'expected list item') if ref($item) ne 'HASH';
            my $separators = $self->_array($item->{separators}, "$where.separators");
            $self->_error($where, 'unsupported list separator')
                if grep { !defined($_) || ref($_) || ($_ ne ';' && $_ ne "\n") } @$separators;
            my $ends_line = grep { $_ eq "\n" } @$separators;
            $self->_error($where, 'unit boundary disagrees with separators')
                if ($i < $unit->{end} - 1 && $ends_line)
                    || ($i == $unit->{end} - 1 && $unit->{end} < @$items && !$ends_line);
            next if ref($item->{statement}) eq 'HASH' && ($item->{statement}{type} // '') eq 'function';
            $self->_statement($item->{statement}, "$where.statement");
            push @returns, $self->_emit('JUMP_RETURN', "$where.statement", 0);
        }
        $self->_patch($_, $self->_address) for @returns;
        push $self->{program}{parse_units}->@*, { start => $start, end => $self->_address };
    }
}

sub _list {
    my ($self, $list, $path) = @_;
    $self->_node($list, 'list', $path);
    my $items = $self->_array($list->{items}, "$path.items");
    $self->_emit('SET_STATUS', $path, 0) if !@$items;
    my @returns;
    for my $i (0 .. $#$items) {
        my $item = $items->[$i];
        my $where = "$path.items[$i]";
        $self->_error($where, 'expected list item') if ref($item) ne 'HASH';
        my $separators = $self->_array($item->{separators}, "$where.separators");
        for my $separator (@$separators) {
            $self->_error($where, 'unsupported list separator')
                if !defined($separator) || ref($separator)
                    || ($separator ne ';' && $separator ne "\n");
        }
        $self->_statement($item->{statement}, "$where.statement");
        push @returns, $self->_emit('JUMP_RETURN', "$where.statement", 0);
    }
    $self->_patch($_, $self->_address) for @returns;
}

sub _word {
    my ($self, $word, $path) = @_;
    $self->_node($word, 'word', $path);
    $self->_string($word->{raw}, "$path.raw");
    my $parts = $self->_array($word->{parts}, "$path.parts");
    my (@compiled, $reconstructed);
    $reconstructed = '';
    for my $i (0 .. $#$parts) {
        my $part = $parts->[$i];
        my $where = "$path.parts[$i]";
        $self->_error($where, 'invalid word part') if ref($part) ne 'HASH';
        if (($part->{type} // '') eq 'text') {
            $self->_string($part->{raw}, "$where.raw");
            push @compiled, { type => 'text', raw => $part->{raw} };
            $reconstructed .= $part->{raw};
        } elsif (($part->{type} // '') eq 'arithmetic_expression') {
            $self->_string($part->{expression}, "$where.expression");
            push @compiled, { type => 'arithmetic_expression', expression => $part->{expression} };
            $reconstructed .= '$((' . $part->{expression} . '))';
        } elsif (($part->{type} // '') eq 'command_substitution') {
            $self->_string($part->{source}, "$where.source");
            push @compiled, { type => 'command_substitution', source => $part->{source} };
            $reconstructed .= '$(' . $part->{source} . ')';
        } else {
            $self->_error($where, 'unknown word part');
        }
    }
    $self->_error($path, 'word parts do not reconstruct raw spelling')
        if $reconstructed ne $word->{raw};
    $self->_check_translation_segments($word->{raw}, $path);
    return { type => 'word', raw => $word->{raw}, parts => \@compiled };
}

sub _raw_word {
    my ($self, $raw, $path) = @_;
    $self->_string($raw, $path);
    $self->_check_translation_segments($raw, $path);
    return { type => 'word', raw => $raw, parts => [{ type => 'text', raw => $raw }] };
}

sub _check_translation_segments {
    my ($self, $raw, $path) = @_;
    for my $item (GRUB::Config::Translation::messages_in_word($raw)) {
        $self->_error($path, 'unterminated translated string') if $item->{unterminated};
    }
}

sub _command_record {
    my ($self, $node, $path) = @_;
    my $name = $self->_string($node->{name}, "$path.name");
    my $arguments = $self->_array($node->{arguments}, "$path.arguments");
    my $nodes = $self->_array($node->{argument_nodes}, "$path.argument_nodes");
    my $words = $self->_array($node->{word_nodes}, "$path.word_nodes");
    $self->_error($path, 'inconsistent command views')
        if @$arguments != @$nodes || !@$words;
    my $name_word = $self->_word($words->[0], "$path.word_nodes[0]");
    $self->_error($path, 'command name does not match its word node') if $name_word->{raw} ne $name;

    my $prefix = $self->_array($node->{prefix_redirections}, "$path.prefix_redirections");
    my $raw_redirects = $self->_array($node->{redirections}, "$path.redirections");
    $self->_error($path, 'redirections are unsupported by the GRUB 2.12 profile')
        if @$prefix || @$raw_redirects;
    my @operands;
    for my $i (0 .. $#$arguments) {
        my ($raw, $structured) = ($arguments->[$i], $nodes->[$i]);
        my $where = "$path.arguments[$i]";
        $self->_error($where, 'redirections are unsupported by the GRUB 2.12 profile')
            if (ref($raw) eq 'HASH' && ($raw->{type} // '') eq 'redirection')
                || (ref($structured) eq 'HASH' && ($structured->{type} // '') eq 'redirection');
        $self->_string($raw, $where);
        my $word = $self->_word($structured, "$path.argument_nodes[$i]");
        $self->_error($where, 'inconsistent word views') if $word->{raw} ne $raw;
        push @operands, $word;
    }
    my @operand_words = grep { $_->{type} eq 'word' } @operands;
    my @all_word_nodes = ($name_word, @operand_words);
    my @all_words = map { $_->{raw} } @all_word_nodes;
    my $raw_words = $self->_array($node->{words}, "$path.words");
    $self->_error($path, 'inconsistent convenience views')
        if !_equal(\@all_words, $raw_words);
    $self->_error($path, 'inconsistent command word nodes') if @$words != @all_words;
    for my $i (0 .. $#$words) {
        my $word = $self->_word($words->[$i], "$path.word_nodes[$i]");
        $self->_error($path, 'inconsistent command word nodes')
            if !_equal($word, $all_word_nodes[$i]);
    }
    my $record = { name => $name_word, operands => \@operands };
    if (exists $node->{block}) {
        my $block = $node->{block};
        $self->_error("$path.block", 'invalid command block') if ref($block) ne 'HASH';
        my $source = $self->_string($block->{source}, "$path.block.source");
        $self->_error("$path.block.source", 'block source must include braces')
            if $source !~ /\A\{.*\}\z/s;
        $self->_node($block->{body}, 'list', "$path.block.body");
        $record->{block} = { source => $source };
    }
    return $record;
}

sub _equal {
    my ($left, $right) = @_;
    return 0 if ref($left) ne ref($right);
    return defined($left) && defined($right) ? $left eq $right
        : !defined($left) && !defined($right) if !ref($left);
    if (ref($left) eq 'ARRAY') {
        return 0 if @$left != @$right;
        for my $i (0 .. $#$left) { return 0 if !_equal($left->[$i], $right->[$i]) }
        return 1;
    }
    return 0 if keys(%$left) != keys(%$right);
    for my $key (keys %$left) {
        return 0 if !exists($right->{$key}) || !_equal($left->{$key}, $right->{$key});
    }
    return 1;
}

sub _defer {
    my ($self, $record, $key, $body, $path, $unit_body) = @_;
    $self->_error($path, 'expected deferred body')
        if ref($body) ne 'HASH' || !defined($body->{type}) || ref($body->{type});
    push $self->{deferred}->@*, [$record, $key, $body, $path, $unit_body];
}

sub _statement {
    my ($self, $node, $path) = @_;
    $self->_error($path, 'expected statement') if ref($node) ne 'HASH';
    my $type = $node->{type} // '';
    if ($type eq 'command') {
        my $index = $self->_constant($self->_command_record($node, $path));
        $self->_defer($self->{program}{constants}[$index]{block}, 'address',
            $node->{block}{body}, "$path.block.body", 0) if exists $node->{block};
        $self->_emit('COMMAND', $path, $index);
    } elsif ($type eq 'break' || $type eq 'continue') {
        my $command = $self->_command_record($node, $path);
        $self->_error($path, 'loop-control type does not match command name')
            if $command->{name}{raw} ne $type;
        my $index = $self->_constant({ kind => $type, command => $command });
        $self->_defer($self->{program}{constants}[$index]{command}{block}, 'address',
            $node->{block}{body}, "$path.block.body", 0) if exists $node->{block};
        $self->_emit('LOOP_CONTROL', $path, $index);
    } elsif ($type eq 'block') {
        $self->_list($node->{body}, "$path.body");
    } elsif ($type eq 'negation') {
        $self->_statement($node->{statement}, "$path.statement");
        $self->_emit('NOT_STATUS', $path);
    } elsif ($type eq 'and_or') {
        $self->_statement($node->{first}, "$path.first");
        my $rest = $self->_array($node->{rest}, "$path.rest");
        $self->_error($path, 'empty conditional chain') if !@$rest;
        for my $i (0 .. $#$rest) {
            my $link = $rest->[$i];
            $self->_error($path, 'invalid conditional operator')
                if ref($link) ne 'HASH' || !defined($link->{operator})
                    || ($link->{operator} ne '&&' && $link->{operator} ne '||');
            my $jump = $self->_emit($link->{operator} eq '&&' ? 'JUMP_FAILURE' : 'JUMP_SUCCESS', $path, 0);
            $self->_statement($link->{pipeline}, "$path.rest[$i].pipeline");
            $self->_patch($jump, $self->_address);
        }
    } elsif ($type eq 'pipeline') {
        $self->_error($path, 'pipelines are unsupported by the GRUB 2.12 profile');
    } elsif ($type eq 'if') {
        $self->_if($node, $path);
    } elsif ($type eq 'while' || $type eq 'until' || $type eq 'for') {
        $self->_loop($node, $path);
    } elsif ($type eq 'case') {
        $self->_case($node, $path);
    } elsif ($type eq 'function' || $type eq 'menuentry' || $type eq 'submenu') {
        $self->_node($node->{body}, 'list', "$path.body") if $type eq 'function' || defined $node->{body};
        my $record;
        if ($type eq 'function') {
            $record = { name => $self->_string($node->{name}, "$path.name") };
        } else {
            my $header = $self->_array($node->{header}, "$path.header");
            my $words = $self->_array($node->{word_nodes}, "$path.word_nodes");
            $self->_error($path, 'inconsistent menu header') if @$header != @$words || !@$header;
            my @compiled;
            for my $i (0 .. $#$header) {
                my $word = $self->_word($words->[$i], "$path.word_nodes[$i]");
                $self->_error($path, 'inconsistent menu word') if $word->{raw} ne $header->[$i];
                push @compiled, $word;
            }
            $record = { kind => $type, header => \@compiled };
        }
        my $index = $self->_constant($record);
        $self->_defer($self->{program}{constants}[$index], 'address', $node->{body}, "$path.body",
            $type ne 'function')
            if $type eq 'function' || defined $node->{body};
        $self->_emit($type eq 'function' ? 'REGISTER_FUNCTION' : 'REGISTER_MENU', $path, $index);
    } else {
        $self->_error($path, "unsupported statement type '$type'");
    }
}

sub _if {
    my ($self, $node, $path) = @_;
    my $clauses = $self->_array($node->{clauses}, "$path.clauses");
    $self->_error($path, 'if needs a clause') if !@$clauses;
    my (@ends, @returns);
    for my $i (0 .. $#$clauses) {
        my $clause = $clauses->[$i];
        $self->_error($path, 'invalid if clause') if ref($clause) ne 'HASH';
        $self->_list($clause->{condition}, "$path.clauses[$i].condition");
        push @returns, $self->_emit('JUMP_RETURN', $path, 0);
        my $failure = $self->_emit('JUMP_FAILURE', $path, 0);
        $self->_list($clause->{body}, "$path.clauses[$i].body");
        push @ends, $self->_emit('JUMP', $path, 0);
        $self->_patch($failure, $self->_address);
    }
    if (defined $node->{else_body}) {
        $self->_list($node->{else_body}, "$path.else_body");
    } else {
        $self->_emit('SET_STATUS', $path, 0);
    }
    $self->_patch($_, $self->_address) for @ends;
    $self->_patch($_, $self->_address) for @returns;
}

sub _loop {
    my ($self, $node, $path) = @_;
    my $status = $self->_slot;
    if ($node->{type} eq 'for') {
        $self->_emit('SET_STATUS', $path, 0);
        $self->_emit('SAVE_STATUS', $path, $status);
    }
    my ($head, $exit, $iterator, @returns);
    my $descriptor_index = $self->_constant({});
    my $descriptor = $self->{program}{constants}[$descriptor_index];
    if ($node->{type} eq 'for') {
        $self->_error($path, 'for requires explicit_in => 0 or 1')
            if !defined($node->{explicit_in}) || ref($node->{explicit_in})
                || $node->{explicit_in} !~ /\A[01]\z/;
        my $words = $self->_array($node->{words}, "$path.words");
        $self->_error($path, 'implicit for loop cannot have explicit words')
            if !$node->{explicit_in} && @$words;
        my @list = map { $self->_raw_word($words->[$_], "$path.words[$_]") } 0 .. $#$words;
        $iterator = $self->_slot;
        $self->_emit('ITER_INIT', $path, $iterator, $self->_constant(\@list),
            $node->{explicit_in} ? 'explicit' : 'positional');
        $self->_emit('LOOP_ENTER', $path, $descriptor_index);
        $head = $self->_address;
        $exit = $self->_emit('ITER_NEXT', $path, $iterator,
            $self->_constant($self->_string($node->{variable}, "$path.variable")), 0);
    } else {
        $self->_emit('LOOP_ENTER', $path, $descriptor_index);
        $head = $self->_address;
        $self->_list($node->{condition}, "$path.condition");
        push @returns, $self->_emit('JUMP_RETURN', $path, 0);
        $exit = $self->_emit($node->{type} eq 'while' ? 'JUMP_FAILURE' : 'JUMP_SUCCESS', $path, 0);
    }
    $self->_list($node->{body}, "$path.body");
    push @returns, $self->_emit('JUMP_RETURN', $path, 0);
    $self->_emit('SAVE_STATUS', $path, $status) if $node->{type} eq 'for';
    $self->_emit('JUMP', $path, $head);
    my $break_finish = $self->_address;
    $self->_emit('RESTORE_STATUS', $path, $status);
    my $normal_finish = $self->_address;
    $self->_patch($_, $normal_finish) for @returns;
    $self->_patch($exit, $node->{type} eq 'for' ? $break_finish : $normal_finish);
    $self->_emit('CLEAR_SLOT', $path, $status);
    $self->_emit('CLEAR_SLOT', $path, $iterator) if defined $iterator;
    $self->_emit('LOOP_LEAVE', $path);
    $descriptor->{break_address} = $break_finish;
    $descriptor->{continue_address} = $head;
    $descriptor->{status_slot} = $status;
    $descriptor->{iterator_slot} = $iterator if defined $iterator;
    $descriptor->{owned_slots} = [$status .. $self->{program}{slots} - 1];
}

sub _patterns {
    my ($self, $tokens, $path) = @_;
    $self->_array($tokens, $path);
    my @tokens = @$tokens;
    shift @tokens if @tokens && $tokens[0] eq '(';
    my (@patterns, @current);
    for my $token (@tokens) {
        $self->_string($token, $path);
        if ($token eq '|') {
            $self->_error($path, 'empty case alternative') if @current != 1;
            push @patterns, $self->_raw_word(shift @current, $path);
        } else {
            push @current, $token;
        }
    }
    $self->_error($path, 'malformed case pattern') if @current != 1;
    push @patterns, $self->_raw_word($current[0], $path);
    return \@patterns;
}

sub _case {
    my ($self, $node, $path) = @_;
    my $slot = $self->_slot;
    my $arms = $self->_array($node->{arms}, "$path.arms");
    $self->_emit('EXPAND_ONE', $path, $slot,
        $self->_constant($self->_raw_word($node->{value}, "$path.value")));
    $self->_emit('SET_STATUS', $path, 0);
    my (@tests, @bodies, @misses, @transfers, @returns);
    for my $i (0 .. $#$arms) {
        my $arm = $arms->[$i];
        $self->_error($path, 'invalid case arm') if ref($arm) ne 'HASH';
        $tests[$i] = $self->_address;
        $misses[$i] = $self->_emit('CASE_NO_MATCH', $path, $slot,
            $self->_constant($self->_patterns($arm->{patterns}, "$path.arms[$i].patterns")), 0);
        $bodies[$i] = $self->_address;
        $self->_list($arm->{body}, "$path.arms[$i].body");
        push @returns, $self->_emit('JUMP_RETURN', $path, 0);
        my $terminator = $arm->{terminator};
        $self->_error($path, 'invalid case terminator')
            if defined($terminator) && $terminator ne ';;' && $terminator ne ';&' && $terminator ne ';;&';
        $self->_error($path, 'only final case arm may omit its terminator')
            if !defined($terminator) && $i != $#$arms;
        $transfers[$i] = [$self->_emit('JUMP', $path, 0), $terminator];
    }
    my $end = $self->_address;
    $self->_emit('CLEAR_SLOT', $path, $slot);
    $self->_patch($_, $end) for @returns;
    for my $i (0 .. $#$arms) {
        $self->_patch($misses[$i], $i < $#$arms ? $tests[$i + 1] : $end);
        my ($jump, $terminator) = $transfers[$i]->@*;
        my $target = $end;
        if ($i < $#$arms && defined $terminator) {
            $target = $bodies[$i + 1] if $terminator eq ';&';
            $target = $tests[$i + 1] if $terminator eq ';;&';
        }
        $self->_patch($jump, $target);
    }
}

sub _validate {
    my ($self) = @_;
    # Operand layouts: address, constant, slot, integer, and iteration mode.
    my @layouts = ('', 'c', 'a', 'a', 'a', 'n', '', 'c', '', 'c',
        'scm', 'sca', 'sc', 'sca', 's', 'c', 's', 's', 'c', '', 'c', 'a');
    my $program = $self->{program};
    my %bounds = (
        a => scalar $program->{code}->@*,
        c => scalar $program->{constants}->@*,
        s => $program->{slots},
    );
    for my $i (0 .. $program->{code}->$#*) {
        my ($op, @args) = $program->{code}[$i]->@*;
        $self->_error("code[$i]", 'invalid opcode')
            if !defined($op) || ref($op) || $op !~ /\A\d+\z/ || $op > $#layouts;
        my @layout = split //, $layouts[$op];
        $self->_error("code[$i]", 'wrong operand count') if @args != @layout;
        for my $j (0 .. $#layout) {
            my ($kind, $value) = ($layout[$j], $args[$j]);
            if ($kind eq 'm') {
                $self->_error("code[$i]", 'invalid iterator mode')
                    if $value ne 'explicit' && $value ne 'positional';
            } else {
                $self->_error("code[$i]", 'invalid operand')
                    if !defined($value) || ref($value) || $value !~ /\A\d+\z/
                        || (exists($bounds{$kind}) && $value >= $bounds{$kind});
            }
        }
    }
    $self->_error('code', 'main range must end with HALT')
        if $program->{code}[$self->{main_end}][0] != $OP{HALT};
    my $previous_end = $self->{main_end};
    for my $range ($self->{ranges}->@*) {
        my ($start, $end) = @$range;
        $self->_error('code', 'invalid deferred range')
            if $start != $previous_end + 1 || $end < $start
                || $program->{code}[$end][0] != $OP{RETURN};
        $previous_end = $end;
    }
    for my $deferred ($self->{deferred}->@*) {
        my ($record, $key, undef, $path) = @$deferred;
        $self->_error($path, 'invalid deferred address')
            if !defined($record->{$key}) || $record->{$key} >= $bounds{a};
    }
    for my $instruction ($program->{code}->@*) {
        next if $instruction->[0] != $OP{LOOP_ENTER};
        my $record = $program->{constants}[ $instruction->[1] ];
        $self->_error('code', 'invalid loop descriptor')
            if ref($record) ne 'HASH'
                || !defined($record->{break_address}) || $record->{break_address} >= $bounds{a}
                || !defined($record->{continue_address}) || $record->{continue_address} >= $bounds{a}
                || !defined($record->{status_slot}) || $record->{status_slot} >= $bounds{s}
                || ref($record->{owned_slots}) ne 'ARRAY'
                || grep { !defined($_) || ref($_) || $_ !~ /\A\d+\z/ || $_ >= $bounds{s} }
                    $record->{owned_slots}->@*;
        $self->_error('code', 'invalid loop iterator slot')
            if exists($record->{iterator_slot}) && $record->{iterator_slot} >= $bounds{s};
    }
}

1;

__END__

=head1 NAME

GRUB::Config::Compiler - compile configuration ASTs into GRUB-IR instructions

=head1 VERSION

version 0.0.3

=head1 SYNOPSIS

    use v5.38;
    use GRUB::Config::Parser;
    use GRUB::Config::Compiler;

    my $ast = GRUB::Config::Parser->parse($text);
    my $program = GRUB::Config::Compiler->compile($ast);

=head1 DESCRIPTION

Requires Perl 5.38. Produces version 5 of the compiler/interpreter contract in
C<OPCODES.md>. Compilation never executes commands, expands words, loads source
files, or accesses boot state. Input ASTs are not mutated and constant records
are copied. Errors identify an AST path.

The result contains C<format>, C<version>, C<entry>, C<slots>, C<constants>,
C<code>, a parallel C<source_map>, C<parse_units>, and C<translatable_strings>, an array of
unique message keys extracted from compiled words. Instructions are arrays with numeric
opcodes and operands. Addresses are instruction indexes. Function and menu
bodies are deferred until after the main C<HALT> and terminate with
C<RETURN>. Direct function definitions are registered at the start of their
parse unit without changing the prior status.
Compiler-emitted C<JUMP_RETURN> checks identify command-list and control-flow
return checkpoints; the runtime need not infer them from source structure.

=head1 CAVEATS

This is a compiler, not an interpreter. Word expansion, arithmetic evaluation,
and command dispatch require interpreter capabilities. Pipelines and
redirections are rejected because upstream GRUB 2.12's grammar does not
provide those constructs. Debian-specific patches have not been verified.

Only supported AST node types are accepted. Older C<for> ASTs without
C<explicit_in> are rejected rather than guessed. Compiler errors use AST paths
because the parser does not attach source locations.

Raw words are preserved; compilation cannot correct
parser information loss or establish conformance to a particular GRUB version.
See C<OPCODES.md> for the bytecode contract and remaining language boundaries.
Loop-control instructions require the interpreter to implement the version 5
runtime loop stack; the compiler does not execute or resolve dynamic counts.

=cut

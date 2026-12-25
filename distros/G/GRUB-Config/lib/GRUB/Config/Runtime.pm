package GRUB::Config::Runtime;

use v5.38;
use Storable qw(dclone);
use Scalar::Util qw(blessed refaddr);
use Math::BigInt;
use Hash::Util::FieldHash qw(fieldhash);
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Translation;

our $VERSION = '0.01';
fieldhash my %blocks;

sub new {
    my ($class, %args) = @_;
    die "dispatch_command callback is required\n" if ref($args{dispatch_command}) ne 'CODE';
    for my $name (qw(source_command select_menu compile_input glob_expand)) {
        die "$name must be a callback\n" if defined($args{$name}) && ref($args{$name}) ne 'CODE';
    }
    my $variables = _initial_map($args{variables}, 'variables');
    die "special status variable cannot be initialized\n" if exists $variables->{'?'};
    $variables->{'?'} = '0';
    my $persistent = _initial_map($args{persistent}, 'persistent');
    my $translations = _translation_map($args{translations});
    my %limits = (instructions => 100_000, frames => 64, input_rounds => 100);
    if (defined $args{limits}) {
        die "limits must be a hash\n" if ref($args{limits}) ne 'HASH';
        for my $key (keys $args{limits}->%*) {
            die "unknown limit $key\n" if !exists $limits{$key};
            my $value = $args{limits}{$key};
            die "invalid limit $key\n" if !defined($value) || ref($value) || $value !~ /\A[1-9][0-9]*\z/;
            $limits{$key} = 0 + $value;
        }
    }
    my $env = bless {
        variables => $variables, persistent => $persistent, translations => $translations,
        functions => {}, menus => { root => [] }, bindings => {}, observations => [],
        next_key => 0, selected => [], status => 0,
    }, 'GRUB::Config::Runtime::Environment';
    return bless {
        env => $env, dispatch => $args{dispatch_command}, source => $args{source_command},
        glob_expand => $args{glob_expand},
        select => $args{select_menu}, compile_input => $args{compile_input}, limits => \%limits, running => 0,
    }, $class;
}

sub _translation_map {
    my ($value) = @_;
    return {} if !defined $value;
    die "translations must be a hash\n" if ref($value) ne 'HASH';
    my %copy;
    for my $key (keys %$value) {
        die "invalid translation value\n" if !defined($value->{$key}) || ref($value->{$key});
        $copy{$key} = "$value->{$key}";
    }
    return \%copy;
}

sub _initial_map {
    my ($value, $name) = @_;
    return {} if !defined $value;
    die "$name must be a hash\n" if ref($value) ne 'HASH';
    my %copy;
    for my $key (keys %$value) {
        die "invalid $name name\n" if $key !~ /\A[A-Za-z_][A-Za-z_0-9]*\z/;
        die "invalid $name value\n" if !defined($value->{$key}) || ref($value->{$key});
        $copy{$key} = "$value->{$key}";
    }
    return \%copy;
}

sub new_child {
    my ($class, %args) = @_;
    my $parent = $args{parent};
    die "parent must be a runtime\n" if !blessed($parent) || !$parent->isa(__PACKAGE__);
    die "unexpected child constructor arguments\n" if grep { $_ ne 'opcodes' && $_ ne 'parent' } keys %args;
    my $program = _program($args{opcodes});
    return bless {
        env => $parent->{env}, dispatch => $parent->{dispatch}, source => $parent->{source},
        glob_expand => $parent->{glob_expand},
        select => $parent->{select}, compile_input => $parent->{compile_input},
        limits => $parent->{limits}, parent => $parent,
        program => $program, scheduled => 0, running => 0,
    }, $class;
}

sub _fail {
    my ($kind, $message, $frame, $cause) = @_;
    my $details = { kind => $kind, message => $message };
    $details->{cause} = $cause if defined $cause;
    if ($frame) {
        $details->{pc} = $frame->{last_pc};
        $details->{opcode} = $frame->{last_opcode};
        $details->{ast_path} = $frame->{program}{source_map}[$frame->{last_pc}]{ast_path}
            if defined($frame->{last_pc});
    }
    die bless $details, 'GRUB::Config::Runtime::Error';
}

sub _number {
    my ($x, $bound) = @_;
    return defined($x) && !ref($x) && $x =~ /\A(?:0|[1-9][0-9]*)\z/
        && (!defined($bound) || $x < $bound);
}

sub _program {
    my ($p) = @_;
    _plain_data($p, {});
    _fail('invalid_ir', 'invalid program header')
        if ref($p) ne 'HASH' || ($p->{format} // '') ne 'GRUB-IR'
            || !defined($p->{version}) || $p->{version} ne '5'
            || ref($p->{code}) ne 'ARRAY' || ref($p->{constants}) ne 'ARRAY'
            || ref($p->{source_map}) ne 'ARRAY' || ref($p->{parse_units}) ne 'ARRAY' || !_number($p->{slots})
            || !_number($p->{entry}, scalar $p->{code}->@*)
            || $p->{source_map}->@* != $p->{code}->@*;
    if (exists $p->{translatable_strings}) {
        _fail('invalid_ir', 'invalid translatable_strings')
            if ref($p->{translatable_strings}) ne 'ARRAY';
        my %seen;
        for my $message ($p->{translatable_strings}->@*) {
            _fail('invalid_ir', 'invalid translatable_strings')
                if !defined($message) || ref($message) || $seen{$message}++;
        }
    }
    my @layouts = ('', 'c', 'a', 'a', 'a', 'n', '', 'c', '', 'c',
        'scm', 'sca', 'sc', 'sca', 's', 'c', 's', 's', 'c', '', 'c', 'a');
    my %bounds = (a => scalar $p->{code}->@*, c => scalar $p->{constants}->@*, s => $p->{slots});
    for my $i (0 .. $p->{code}->$#*) {
        my $ins = $p->{code}[$i];
        _fail('invalid_ir', "invalid instruction $i")
            if ref($ins) ne 'ARRAY' || !@$ins || !_number($ins->[0], scalar @layouts);
        _fail('invalid_ir', "invalid source map at $i")
            if ref($p->{source_map}[$i]) ne 'HASH' || !defined($p->{source_map}[$i]{ast_path})
                || ref($p->{source_map}[$i]{ast_path});
        my @types = split //, $layouts[$ins->[0]];
        _fail('invalid_ir', "invalid instruction arity at $i") if $#$ins != @types;
        for my $j (0 .. $#types) {
            my ($type, $v) = ($types[$j], $ins->[$j + 1]);
            _fail('invalid_ir', "invalid operand at $i")
                if $type eq 'm' ? (!defined($v) || ref($v) || ($v ne 'explicit' && $v ne 'positional'))
                : !_number($v, $bounds{$type});
        }
        my ($op, $index) = @$ins;
        _fail('unsupported', "pipeline opcode at $i is unsupported by the GRUB 2.12 profile")
            if $op == 15;
        next if !grep { $op == $_ } (1, 7, 9, 10, 11, 12, 13, 18, 20);
        my $record = $p->{constants}[$op == 10 || $op == 11 || $op == 12 || $op == 13 ? $ins->[2] : $index];
        if ($op == 1 || $op == 20) {
            my $command = $op == 20 && ref($record) eq 'HASH' ? $record->{command} : $record;
            _fail('invalid_ir', "invalid command at $i")
                if ref($command) ne 'HASH' || ref($command->{name}) ne 'HASH'
                    || ref($command->{operands}) ne 'ARRAY';
            _fail('invalid_ir', "invalid loop control at $i")
                if $op == 20 && (($record->{kind} // '') ne 'break' && ($record->{kind} // '') ne 'continue');
            _word_record($command->{name});
            _fail('invalid_ir', "loop-control kind and command disagree at $i")
                if $op == 20 && $command->{name}{raw} ne $record->{kind};
            for my $operand ($command->{operands}->@*) {
                _fail('invalid_ir', "invalid command operand at $i") if ref($operand) ne 'HASH';
                if (($operand->{type} // '') eq 'word') {
                    _word_record($operand);
                } elsif (($operand->{type} // '') eq 'redirection') {
                    _fail('unsupported', "redirection operand at $i is unsupported by the GRUB 2.12 profile");
                } else {
                    _fail('invalid_ir', "invalid operand type at $i");
                }
            }
            if (exists $command->{block}) {
                my $block = $command->{block};
                _fail('invalid_ir', "invalid command block at $i")
                    if ref($block) ne 'HASH' || keys(%$block) != 2
                        || !defined($block->{source}) || ref($block->{source})
                        || $block->{source} !~ /\A\{.*\}\z/s
                        || !_number($block->{address}, $bounds{a});
            }
        } elsif ($op == 7 || $op == 9) {
            _fail('invalid_ir', "invalid registration at $i")
                if ref($record) ne 'HASH';
            if ($op == 7) {
                _fail('invalid_ir', "invalid function at $i")
                    if !defined($record->{name}) || ref($record->{name})
                        || !_number($record->{address}, $bounds{a});
            } else {
                _fail('invalid_ir', "invalid menu at $i")
                    if ($record->{kind} // '') !~ /\A(?:menuentry|submenu)\z/ || ref($record->{header}) ne 'ARRAY';
                _word_record($_) for $record->{header}->@*;
                _fail('invalid_ir', "invalid menu header at $i")
                    if $record->{header}->@* < 2 || $record->{header}[0]{raw} ne $record->{kind}
                        || (exists($record->{address}) && !_number($record->{address}, $bounds{a}));
            }
        } elsif ($op == 10 || $op == 13) {
            _fail('invalid_ir', "invalid word list at $i") if ref($record) ne 'ARRAY';
            _word_record($_) for @$record;
        } elsif ($op == 11) {
            _fail('invalid_ir', "invalid variable at $i") if !defined($record) || ref($record);
        } elsif ($op == 12) {
            _word_record($record);
        } elsif ($op == 18) {
            _fail('invalid_ir', "invalid loop at $i")
                if ref($record) ne 'HASH' || !_number($record->{break_address}, $bounds{a})
                    || !_number($record->{continue_address}, $bounds{a})
                    || !_number($record->{status_slot}, $bounds{s})
                    || ref($record->{owned_slots}) ne 'ARRAY';
            for my $slot ($record->{owned_slots}->@*) {
                _fail('invalid_ir', "invalid loop slot at $i") if !_number($slot, $bounds{s});
            }
            _fail('invalid_ir', "invalid iterator slot at $i")
                if exists($record->{iterator_slot}) && !_number($record->{iterator_slot}, $bounds{s});
        }
    }
    _validate_ranges($p);
    return dclone($p);
}

sub _validate_ranges {
    my ($p) = @_;
    my $code = $p->{code};
    my ($halt) = grep { $code->[$_][0] == 0 } 0 .. $#$code;
    _fail('invalid_ir', 'missing main HALT') if !defined($halt) || $p->{entry} > $halt;
    my (%entries, %menus);
    for my $ins (@$code) {
        my ($op, $index) = @$ins;
        if ($op == 7 || $op == 9) {
            next if $op == 9 && !exists $p->{constants}[$index]{address};
            $entries{$p->{constants}[$index]{address}} = 1;
            $menus{$p->{constants}[$index]{address}} = 1 if $op == 9;
        }
        if ($op == 1 || $op == 20) {
            my $record = $p->{constants}[$index];
            my $command = $op == 20 ? $record->{command} : $record;
            $entries{$command->{block}{address}} = 1 if exists $command->{block};
        }
    }
    my @entries = sort { $a <=> $b } keys %entries;
    _fail('invalid_ir', 'deferred entry overlaps main program')
        if grep { $_ <= $halt } @entries;
    _fail('invalid_ir', 'unbound instructions after main HALT')
        if $halt < $#$code && (!@entries || $entries[0] != $halt + 1);
    my @ranges = ([0, $halt], map {
        [$entries[$_], $_ == $#entries ? $#$code : $entries[$_ + 1] - 1]
    } 0 .. $#entries);
    my $unit_index = 0;
    for my $range (@ranges) {
        my ($start, $terminal) = @$range;
        next if $start != 0 && !$menus{$start};
        my $next = $start;
        while ($unit_index < $p->{parse_units}->@*) {
            my $peek = $p->{parse_units}[$unit_index];
            last if $next == $terminal
                && (ref($peek) ne 'HASH' || !defined($peek->{start}) || ref($peek->{start}) || $peek->{start} ne "$next");
            my $unit = $p->{parse_units}[$unit_index++];
            _fail('invalid_ir', 'invalid parse unit boundaries')
                if ref($unit) ne 'HASH' || keys(%$unit) != 2
                    || !_number($unit->{start}) || !_number($unit->{end})
                    || $unit->{start} != $next || $unit->{end} < $next
                    || $unit->{end} > $terminal;
            $next = $unit->{end};
        }
        _fail('invalid_ir', 'invalid parse unit boundaries') if $next != $terminal;
    }
    _fail('invalid_ir', 'invalid parse unit boundaries')
        if $unit_index != $p->{parse_units}->@*;
    for my $range (@ranges) {
        my ($start, $end) = @$range;
        my $terminal = $start == 0 ? 0 : 8;
        _fail('invalid_ir', 'deferred body must end in RETURN')
            if $code->[$end][0] != $terminal;
        for my $pc ($start .. $end) {
            my ($op, @a) = $code->[$pc]->@*;
            _fail('invalid_ir', "unexpected terminal instruction at $pc")
                if ($op == 0 || $op == 8) && $pc != $end;
            my @targets = ($op >= 2 && $op <= 4) || $op == 21 ? ($a[0])
                : $op == 11 || $op == 13 ? ($a[2]) : ();
            if ($op == 18) {
                my $loop = $p->{constants}[$a[0]];
                push @targets, $loop->{break_address}, $loop->{continue_address};
            }
            _fail('invalid_ir', "branch crosses instruction range at $pc")
                if grep { $_ < $start || $_ > $end } @targets;
        }
    }
}

sub _plain_data {
    my ($value, $active) = @_;
    return if !ref($value);
    my $type = ref($value);
    _fail('invalid_ir', 'program must contain only plain data')
        if blessed($value) || ($type ne 'ARRAY' && $type ne 'HASH');
    my $id = refaddr($value);
    _fail('invalid_ir', 'cyclic program data') if $active->{$id};
    local $active->{$id} = 1;
    _plain_data($_, $active) for $type eq 'ARRAY' ? @$value : values %$value;
}

sub _word_record {
    my ($w) = @_;
    _fail('invalid_ir', 'invalid word record')
        if ref($w) ne 'HASH' || ($w->{type} // '') ne 'word' || !defined($w->{raw})
            || ref($w->{raw}) || ref($w->{parts}) ne 'ARRAY';
    my $reconstructed = '';
    for my $part ($w->{parts}->@*) {
        _fail('invalid_ir', 'invalid word part')
            if ref($part) ne 'HASH' || ($part->{type} // '') !~ /\A(?:text|arithmetic_expression|command_substitution)\z/;
        my $key = $part->{type} eq 'text' ? 'raw'
            : $part->{type} eq 'arithmetic_expression' ? 'expression' : 'source';
        _fail('invalid_ir', 'invalid word part value') if !defined($part->{$key}) || ref($part->{$key});
        $reconstructed .= $part->{type} eq 'text' ? $part->{$key}
            : $part->{type} eq 'arithmetic_expression' ? '$((' . $part->{$key} . '))'
            : '$(' . $part->{$key} . ')';
    }
    _fail('invalid_ir', 'word parts do not reconstruct raw spelling') if $reconstructed ne $w->{raw};
}

sub _frame {
    my ($self, $program, $pc, $positional, $scope, $kind) = @_;
    return { runtime => $self, program => $program, pc => $pc, slots => [],
        positional => $positional, scope => $scope, kind => $kind, menu => 'root' };
}

sub _block_capability {
    my ($self, $program, $record) = @_;
    my $block = bless \do { my $token }, 'GRUB::Config::Runtime::Block';
    $blocks{$block} = { env => $self->{env}, program => $program, address => $record->{address} };
    return $block;
}

sub _status {
    my ($self, $value) = @_;
    $self->{env}{status} = $value;
    $self->{env}{variables}{'?'} = "$value";
}

sub _invert_status {
    my ($self) = @_;
    $self->_status($self->{env}{status} == 0 ? 1 : 0);
}

sub run {
    my ($self, $input) = @_;
    _fail('state', 'runtime environment is already running') if $self->{env}{active};
    my $program = defined($input) ? _program($input) : $self->{program};
    _fail('invalid_ir', 'no program supplied') if !$program;
    my $engine = { frames => [], loops => [], steps => 0, status => 0 };
    local $self->{running} = 1;
    local $self->{env}{active} = 1;
    local $self->{env}{return_pending} = 0;
    $self->_status(0);
    push $engine->{frames}->@*, $self->_frame($program, $program->{entry}, undef, {}, 'main');
    my $outcome = $self->_execute($engine);
    return $self->_result($outcome);
}

sub _result {
    my ($self, $outcome, $selected_key) = @_;
    return {
        status => $self->{env}{status}, outcome => $outcome // 'completed',
        selected_key => $selected_key,
        observations => dclone($self->{env}{observations}),
        state => $self->{env}->snapshot,
    };
}

sub snapshot {
    my ($self) = @_;
    return $self->{env}->snapshot;
}

sub boot_menu {
    my ($self) = @_;
    _fail('state', 'runtime environment is already running') if $self->{env}{active};
    _fail('unsupported', 'menu selection callback is not configured') if !$self->{select};
    local $self->{running} = 1;
    local $self->{env}{active} = 1;
    local $self->{env}{return_pending} = 0;
    my $engine = { frames => [], loops => [], steps => 0 };
    my ($menu, @path) = ('root');
    my $selected_key;
    my $selector = $self->{env}{variables}{default};
    my @parts = defined($selector) ? split(/>/, $selector, -1) : ();
    my $rounds = 0;
    while (1) {
        my $items = $self->{env}{menus}{$menu};
        my $candidate = _candidate($items, $parts[0]);
        my $context = bless {
            path => [@path], selector => @parts ? join('>', @parts) : undef,
            state => $self->{env}->snapshot,
            resolved => $candidate ? 1 : 0,
        }, 'GRUB::Config::Runtime::MenuContext';
        my $response;
        my $ok = eval {
            $response = $self->{select}->(dclone($items), $candidate ? dclone($candidate) : undef, $context);
            1;
        };
        if (!$ok) {
            my $error = $@;
            _fail('callback', "menu callback failed: $error", undef, $error);
        }
        _fail('callback', 'invalid menu selection response') if ref($response) ne 'HASH';
        if (($response->{type} // '') eq 'input') {
            _fail('limit', 'menu input limit exceeded') if ++$rounds > $self->{limits}{input_rounds};
            my $input = $response->{input};
            _fail('callback', 'invalid menu input') if ref($input) ne 'HASH';
            if (($input->{type} // '') eq 'selector') {
                _fail('callback', 'invalid menu selector') if !defined($input->{value}) || ref($input->{value});
                @parts = split(/>/, $input->{value}, -1);
                next;
            }
            if (($input->{type} // '') eq 'script') {
                _fail('callback', 'invalid menu script') if !defined($input->{source}) || ref($input->{source});
                _fail('unsupported', 'menu input compilation capability is not configured') if !$self->{compile_input};
                my $program;
                my $compiled = eval { $program = $self->{compile_input}->($input->{source}); 1 };
                if (!$compiled) { my $error = $@; _fail('callback', "menu compilation failed: $error", undef, $error) }
                $program = _program($program);
                my $frame = $self->_frame($program, $program->{entry}, undef, {}, 'input');
                $frame->{menu} = $menu;
                push $engine->{frames}->@*, $frame;
                my $outcome = $self->_execute($engine);
                return $self->_result($outcome, $selected_key) if $outcome eq 'boot_requested';
                $selector = $self->{env}{variables}{default};
                @parts = defined($selector) ? split(/>/, $selector, -1) : ();
                next;
            }
            _fail('callback', 'unknown menu input type');
        }
        _fail('callback', 'invalid menu item selection')
            if ($response->{type} // '') ne 'item' || !defined($response->{key}) || ref($response->{key});
        my ($selected) = grep { $_->{key} eq $response->{key} } @$items;
        _fail('callback', 'selected item is not in the current menu') if !$selected;
        my $follow = $candidate && $candidate->{key} eq $selected->{key};
        @parts = $follow ? @parts[1 .. $#parts] : ();
        push $self->{env}{selected}->@*, $selected->{key};
        $selected_key = $selected->{key};
        my $binding = $self->{env}{bindings}{$selected->{key}};
        if ($selected->{kind} eq 'submenu') {
            push @path, $selected->{key};
            $menu = $selected->{key};
            if (!exists $self->{env}{menus}{$menu}) {
                $self->{env}{menus}{$menu} = [];
                my $frame = $self->_frame($binding->{program}, $binding->{address},
                    { params => [ $binding->{params}->@* ] }, {}, 'menu');
                $frame->{menu} = $menu;
                push $engine->{frames}->@*, $frame;
                my $outcome = $self->_execute($engine);
                return $self->_result($outcome, $selected_key) if $outcome eq 'boot_requested';
            }
            next;
        }
        _fail('menu', 'selector continues beyond a menu entry') if @parts;
        my $frame = $self->_frame($binding->{program}, $binding->{address},
            { params => [ $binding->{params}->@* ] }, {}, 'menu');
        $frame->{menu} = $menu;
        push $engine->{frames}->@*, $frame;
        return $self->_result($self->_execute($engine), $selected_key);
    }
}

sub _candidate {
    my ($items, $selector) = @_;
    return if !defined $selector;
    if ($selector =~ /\A(?:0|[1-9][0-9]*)\z/) {
        return $items->[$selector] if $selector < @$items;
        return;
    }
    my @matches = grep { (defined($_->{grub_id}) && $_->{grub_id} eq $selector) || $_->{title} eq $selector } @$items;
    return @matches == 1 ? $matches[0] : undef;
}

sub _response {
    my ($self, $engine, $frame, $response, $invert) = @_;
    _fail('callback', 'callback must return a hash', $frame) if ref($response) ne 'HASH';
    if (exists $response->{action}) {
        my $action = $response->{action};
        _fail('callback', 'invalid callback action', $frame) if ref($action) ne 'HASH';
        if (($action->{type} // '') eq 'execute_child') {
            _fail('callback', 'child action cannot include a status', $frame)
                if keys(%$response) != 1 || keys(%$action) != 2;
            my $child = $action->{child};
            _fail('callback', 'invalid source child', $frame)
                if !blessed($child) || !$child->isa(__PACKAGE__) || !$child->{parent}
                    || refaddr($child->{parent}) != refaddr($self) || $child->{scheduled}
                    || refaddr($child->{env}) != refaddr($self->{env});
            _fail('limit', 'frame limit exceeded', $frame) if $engine->{frames}->@* >= $self->{limits}{frames};
            $child->{scheduled} = 1;
            my $next = $child->_frame($child->{program}, $child->{program}{entry},
                $frame->{positional}, $frame->{scope}, 'source');
            $next->{menu} = $frame->{menu};
            $next->{invert_return} = $invert;
            if ($engine->{transfer}) {
                ++$next->{pc} while $next->{program}{code}[$next->{pc}][0] != 0;
                $self->_status(0);
            }
            push $engine->{frames}->@*, $next;
            return;
        }
        if (($action->{type} // '') eq 'execute_block') {
            _fail('callback', 'invalid execute_block action', $frame)
                if keys(%$response) != 1 || keys(%$action) != 3 || ref($action->{resume}) ne 'CODE';
            my $capability = $action->{block};
            my $binding = blessed($capability) && $capability->isa('GRUB::Config::Runtime::Block')
                ? $blocks{$capability} : undef;
            _fail('callback', 'invalid block capability', $frame)
                if !$binding || refaddr($binding->{env}) != refaddr($self->{env});
            _fail('limit', 'frame limit exceeded', $frame) if $engine->{frames}->@* >= $self->{limits}{frames};
            my $next = $self->_frame($binding->{program}, $binding->{address},
                $frame->{positional}, $frame->{scope}, 'block');
            $next->{menu} = $frame->{menu};
            $next->{resume} = $action->{resume};
            $next->{block} = $capability;
            $next->{command_invert} = $invert;
            my $end = $binding->{address};
            ++$end while $binding->{program}{code}[$end][0] != 8;
            $next->{pc} = $end if $engine->{transfer};
            $self->_status(0) if $engine->{transfer};
            push $engine->{frames}->@*, $next;
            return;
        }
        if (($action->{type} // '') eq 'boot') {
            _fail('callback', 'invalid boot status', $frame) if !_number($response->{status});
            _fail('callback', 'invalid boot action response', $frame)
                if keys(%$response) != 2 || keys(%$action) != 2;
            _fail('callback', 'invalid boot observation', $frame) if ref($action->{observation}) ne 'HASH';
            push $self->{env}{observations}->@*, dclone($action->{observation});
            $self->_status($response->{status});
            return 'boot_requested';
        }
        _fail('callback', 'unknown callback action', $frame);
    }
    _fail('callback', 'invalid command status response', $frame)
        if keys(%$response) != 1 || !_number($response->{status});
    $self->_status($response->{status});
    $self->_invert_status if $invert;
    $self->_advance_transfer($engine) if $engine->{transfer};
    return;
}

sub _execute {
    my ($self, $engine) = @_;
    while ($engine->{frames}->@*) {
        my $frame = $engine->{frames}[-1];
        my $rt = $frame->{runtime};
        _fail('limit', 'instruction limit exceeded', $frame) if ++$engine->{steps} > $self->{limits}{instructions};
        my $pc = $frame->{pc}++;
        _fail('invalid_ir', 'execution fell outside the program', $frame)
            if !_number($pc, scalar $frame->{program}{code}->@*);
        my ($op, @a) = $frame->{program}{code}[$pc]->@*;
        $frame->{last_pc} = $pc;
        $frame->{last_opcode} = $op;
        my $constants = $frame->{program}{constants};
        if ($op == 0 || $op == 8) {
            pop $engine->{frames}->@*;
            $engine->{loops} = [grep { $_->{frame} != $frame } $engine->{loops}->@*];
            $rt->{env}{return_pending} = 0 if $frame->{kind} eq 'function';
            $rt->_invert_status if $frame->{invert_return};
            if ($frame->{kind} eq 'block') {
                my $caller = $engine->{frames}[-1];
                my $context = bless { runtime => $rt, frame => $caller, block => $frame->{block} },
                    'GRUB::Config::Runtime::Context';
                my $response;
                my $ok = eval {
                    $response = $frame->{resume}->($rt->{env}, { status => $rt->{env}{status} }, $context);
                    1;
                };
                if (!$ok) {
                    my $error = $@;
                    _fail('callback', "block continuation failed: $error", $caller, $error);
                }
                my $outcome = $rt->_response($engine, $caller, $response, $frame->{command_invert});
                return $outcome if $outcome;
            } elsif ($engine->{transfer} && $frame->{kind} eq 'source') {
                $rt->_advance_transfer($engine);
            }
        } elsif ($op == 1 || $op == 20) {
            my $rec = $constants->[$a[0]];
            my $command = $op == 20 ? $rec->{command} : $rec;
            my $name = $rt->_one($command->{name}{raw}, $frame);
            my @argv;
            for my $operand ($command->{operands}->@*) {
                if ($operand->{type} eq 'word') {
                    push @argv, $rt->_expand($operand->{raw}, $frame);
                } else {
                    _fail('unsupported', 'redirections are unsupported by the GRUB 2.12 profile', $frame);
                }
            }
            my $block;
            if (exists $command->{block}) {
                push @argv, $command->{block}{source};
                $block = $rt->_block_capability($frame->{program}, $command->{block});
            }
            my $invert = $name eq '!';
            if ($invert) {
                if (!@argv) {
                    $rt->_status(18);
                    next;
                }
                $name = shift @argv;
            }
            if ($name eq 'break' || $name eq 'continue') {
                $rt->_control($engine, $frame, $name, \@argv, $invert);
                next;
            }
            if ($name eq 'shift' || $name eq 'setparams') {
                $rt->_positional_control($frame, $name, \@argv);
                $rt->_invert_status if $invert;
                next;
            }
            if ($name eq 'return') {
                $rt->_return_control($frame, \@argv, $invert);
                next;
            }
            my $context = bless { runtime => $rt, frame => $frame, block => $block },
                'GRUB::Config::Runtime::Context';
            my $request = { name => $name, argv => [@argv], redirections => [],
                phase => 'execute', location => { pc => $pc, ast_path => $frame->{program}{source_map}[$pc]{ast_path} } };
            $request->{block} = $block if defined $block;
            my $callback = $name eq 'source' ? $rt->{source} : $rt->{dispatch};
            _fail('unsupported', 'source callback is not configured', $frame) if !$callback;
            my $response;
            my $ok = eval {
                $response = $name eq 'source'
                    ? $callback->($rt->{env}, [@argv], $context)
                    : $callback->($rt->{env}, $request, $context);
                1;
            };
            if (!$ok) {
                my $error = $@;
                _fail('callback', "command callback failed: $error", $frame, $error);
            }
            _fail('callback', 'callback must return a hash', $frame) if ref($response) ne 'HASH';
            if (($response->{type} // '') eq 'unhandled' && $name ne 'source') {
                _fail('callback', 'unhandled response has extra fields', $frame)
                    if keys(%$response) != 1;
                my $binding = $rt->{env}{functions}{$name};
                _fail('unsupported', "unknown command $name", $frame) if !$binding;
                _fail('limit', 'frame limit exceeded', $frame) if $engine->{frames}->@* >= $self->{limits}{frames};
                my $next = $rt->_frame($binding->{program}, $binding->{address}, { params => \@argv }, {}, 'function');
                $next->{menu} = $frame->{menu};
                $next->{invert_return} = $invert;
                push $engine->{frames}->@*, $next;
                next;
            }
            my $outcome = $rt->_response($engine, $frame, $response, $invert);
            return $outcome if $outcome;
        } elsif ($op == 2) { $frame->{pc} = $a[0] }
        elsif ($op == 3) { $frame->{pc} = $a[0] if $rt->{env}{status} == 0 }
        elsif ($op == 4) { $frame->{pc} = $a[0] if $rt->{env}{status} != 0 }
        elsif ($op == 5) { $self->_status($a[0]) }
        elsif ($op == 6) { $self->_status($rt->{env}{status} == 0 ? 1 : 0) }
        elsif ($op == 7) {
            my $record = $constants->[$a[0]];
            $rt->{env}{functions}{$record->{name}} = { program => $frame->{program}, address => $record->{address} };
            $self->_status(0);
        } elsif ($op == 9) {
            $rt->_register_menu($constants->[$a[0]], $frame);
            $self->_status(0);
        } elsif ($op == 10) {
            my @items = $a[2] eq 'positional' ? ($frame->{positional} ? $frame->{positional}{params}->@* : ())
                : map { $rt->_expand($_->{raw}, $frame) } $constants->[$a[1]]->@*;
            $frame->{slots}[$a[0]] = \@items;
        } elsif ($op == 11) {
            my $iter = $frame->{slots}[$a[0]];
            _fail('invalid_ir', 'invalid iterator state', $frame) if ref($iter) ne 'ARRAY';
            if (@$iter) { $rt->{env}->set_var($constants->[$a[1]], shift @$iter) }
            else { $frame->{pc} = $a[2] }
        } elsif ($op == 12) {
            $frame->{slots}[$a[0]] = $rt->_one($constants->[$a[1]]{raw}, $frame);
        } elsif ($op == 13) {
            my $value = $frame->{slots}[$a[0]];
            _fail('invalid_ir', 'invalid case selector', $frame) if !defined($value) || ref($value);
            my $matched = 0;
            for my $pattern ($constants->[$a[1]]->@*) {
                if ($rt->_case_match($pattern->{raw}, $value, $frame)) { $matched = 1; last }
            }
            $frame->{pc} = $a[2] if !$matched;
        } elsif ($op == 14) { undef $frame->{slots}[$a[0]] }
        elsif ($op == 15) { _fail('unsupported', 'pipelines are unsupported by the GRUB 2.12 profile', $frame) }
        elsif ($op == 16) { $frame->{slots}[$a[0]] = $rt->{env}{status} }
        elsif ($op == 17) {
            my $value = $frame->{slots}[$a[0]];
            _fail('invalid_ir', 'invalid saved status', $frame) if !_number($value);
            $self->_status($value);
        } elsif ($op == 18) {
            push $engine->{loops}->@*, { frame => $frame, descriptor => $constants->[$a[0]], scope => $frame->{scope} };
        } elsif ($op == 19) {
            my $loop = pop $engine->{loops}->@*;
            _fail('invalid_ir', 'loop stack mismatch', $frame) if !$loop || $loop->{frame} != $frame;
        } elsif ($op == 21) {
            $frame->{pc} = $a[0] if $rt->{env}{return_pending};
        }
    }
    return 'completed';
}

sub _grub_unsigned {
    my ($text) = @_;
    $text =~ s/\A[ \t\r\n]+//;
    my $base = 10;
    if ($text =~ s/\A0x//) { $base = 16 }
    elsif ($text =~ /\A0[0-7]/) { $base = 8 }
    my $n = Math::BigInt->new(0);
    my $max = Math::BigInt->new('18446744073709551615');
    my $digits = 0;
    while (length $text) {
        my $c = substr($text, 0, 1);
        last if $c !~ /[0-9a-fA-F]/;
        my $digit = $c =~ /[0-9]/ ? 0 + $c : 10 + ord(lc($c)) - ord('a');
        last if $digit >= $base;
        my $next = $n->copy->bmul($base)->badd($digit);
        return (undef, 11, 1) if $next->bcmp($max) > 0;
        $n = $next;
        ++$digits;
        substr($text, 0, 1, '');
    }
    return ($n, $digits ? 0 : 10, length($text) > 0);
}

sub _positional_control {
    my ($self, $frame, $name, $argv) = @_;
    my $scope = $frame->{positional};
    if ($name eq 'setparams') {
        $self->_status($scope ? 0 : 17);
        $scope->{params} = [@$argv] if $scope;
        return;
    }
    if (!$scope) { $self->_status(0); return }
    if (@$argv > 1) { $self->_status(18); return }
    my $count = 1;
    if (@$argv) {
        my ($number, $error, $trailing) = _grub_unsigned($argv->[0]);
        if ($trailing || $error == 11) { $self->_status(18); return }
        $count = $number->bstr;
    }
    if ($count > $scope->{params}->@*) { $self->_status(18); return }
    splice $scope->{params}->@*, 0, 0 + $count;
    $self->_status(0);
}

sub _return_control {
    my ($self, $frame, $argv, $invert) = @_;
    if (!$frame->{positional} || @$argv > 1) {
        $self->_status(18);
        $self->_invert_status if $invert;
        return;
    }
    my $status = $self->{env}{status};
    if (@$argv) {
        my ($number, $error, $trailing) = _grub_unsigned($argv->[0]);
        if ($error || $trailing) {
            $self->_status($error || 18);
            $self->_invert_status if $invert;
            return;
        }
        _fail('unsupported', 'return status outside signed 32-bit range', $frame)
            if $number > 2147483647;
        $status = 0 + $number->bstr;
    }
    $self->_status($status);
    $self->_invert_status if $invert;
    $self->{env}{return_pending} = 1;
}

sub _control {
    my ($self, $engine, $frame, $name, $argv, $invert) = @_;
    if (@$argv > 1 || (@$argv && $argv->[0] !~ /\A[0-9]+\z/)
            || (@$argv && $argv->[0] !~ /[1-9]/)) {
        $self->_status(18);
        $self->_invert_status if $invert;
        return;
    }
    $self->_status(0);
    $self->_invert_status if $invert;
    my @eligible = grep { $_->{scope} == $frame->{scope} } $engine->{loops}->@*;
    return if !@eligible;
    my $count = @$argv ? $argv->[0] : 1;
    $count = @eligible if $count > @eligible;
    my $target = $eligible[-$count];
    $engine->{transfer} = { target => $target, name => $name };
    $self->_advance_transfer($engine);
}

sub _advance_transfer {
    my ($self, $engine) = @_;
    my $transfer = $engine->{transfer};
    my $target = $transfer->{target};
    while ($engine->{frames}[-1] != $target->{frame}) {
        my $current = $engine->{frames}[-1];
        if ($current->{kind} eq 'block') {
            ++$current->{pc} while $current->{program}{code}[$current->{pc}][0] != 8;
            return;
        }
        my $removed = pop $engine->{frames}->@*;
        $engine->{loops} = [grep { $_->{frame} != $removed } $engine->{loops}->@*];
        $self->_invert_status if $removed->{invert_return};
    }
    while ($engine->{loops}[-1] != $target) {
        my $inner = pop $engine->{loops}->@*;
        undef $inner->{frame}{slots}[$_] for $inner->{descriptor}{owned_slots}->@*;
    }
    my $desc = $target->{descriptor};
    for my $slot ($desc->{owned_slots}->@*) {
        next if $slot == $desc->{status_slot};
        next if defined($desc->{iterator_slot}) && $slot == $desc->{iterator_slot};
        undef $target->{frame}{slots}[$slot];
    }
    $target->{frame}{slots}[ $desc->{status_slot} ] = $self->{env}{status};
    $target->{frame}{pc} = $desc->{$transfer->{name} eq 'break' ? 'break_address' : 'continue_address'};
    delete $engine->{transfer};
}

sub _one {
    my ($self, $raw, $frame) = @_;
    my @values = $self->_expand($raw, $frame);
    _fail('expansion', 'expected exactly one expanded word', $frame) if @values != 1;
    return $values[0];
}

sub _case_match {
    my ($self, $raw, $value, $frame) = @_;
    my ($quote, @tokens) = ('');
    my %translations = map { $_->{start} => $_ } GRUB::Config::Translation::messages_in_word($raw);
    for (my $i = 0; $i < length $raw; ++$i) {
        my $c = substr($raw, $i, 1);
        if (my $segment = $translations{$i}) {
            _fail('expansion', 'unterminated translated string', $frame) if $segment->{unterminated};
            push @tokens, map { ['literal', $_] } split //, $self->_translate($segment->{message}, $frame);
            $i += $segment->{length} - 1;
            next;
        }
        if ($quote eq "'") {
            if ($c eq "'") { $quote = '' } else { push @tokens, ['literal', $c] }
            next;
        }
        if ($c eq "'" && !$quote) { $quote = "'"; next }
        if ($c eq '"') { $quote = $quote eq '"' ? '' : '"'; next }
        if ($c eq '\\') {
            _fail('expansion', 'trailing escape in case pattern', $frame) if ++$i >= length $raw;
            my $next = substr($raw, $i, 1);
            if ($quote eq '"' && $next !~ /[\\\$"\n]/) { push @tokens, ['literal', '\\'] }
            push @tokens, ['literal', $next] if $next ne "\n";
            next;
        }
        _fail('unsupported', 'variable expansion in case patterns is not implemented', $frame) if $c eq '$';
        _fail('unsupported', 'character classes in case patterns are not implemented', $frame)
            if !$quote && $c eq '[';
        push @tokens, !$quote && $c eq '*' ? ['star'] : !$quote && $c eq '?' ? ['any'] : ['literal', $c];
    }
    _fail('expansion', 'unterminated quote in case pattern', $frame) if $quote;
    my ($v, $p, $star, $retry) = (0, 0, -1, 0);
    while ($v < length $value) {
        if ($p < @tokens && ($tokens[$p][0] eq 'any'
                || ($tokens[$p][0] eq 'literal' && $tokens[$p][1] eq substr($value, $v, 1)))) {
            ++$p; ++$v;
        } elsif ($p < @tokens && $tokens[$p][0] eq 'star') {
            $star = $p++; $retry = $v;
        } elsif ($star >= 0) {
            $p = $star + 1; $v = ++$retry;
        } else {
            return 0;
        }
    }
    ++$p while $p < @tokens && $tokens[$p][0] eq 'star';
    return $p == @tokens;
}

sub _translate {
    my ($self, $message, $frame) = @_;
    my %allowed;
    GRUB::Config::Translation::interpolate($message, sub ($name) { $allowed{$name} = 1; return '' });
    my $template = exists $self->{env}{translations}{$message}
        ? $self->{env}{translations}{$message} : $message;
    return GRUB::Config::Translation::interpolate($template, sub ($name) {
        return '' if !exists $allowed{$name};
        return scalar($frame->{positional}{params}->@*)
            if $name eq '#' && $frame->{positional};
        return $self->{env}{variables}{$name} // '';
    });
}

sub _expand {
    my ($self, $raw, $frame) = @_;
    my $quote = '';
    my @fields = ({ word => '', pattern => '', present => 0, wildcard => 0 });
    my $next_field = sub {
        push @fields, { word => '', pattern => '', present => 0, wildcard => 0 }
            if $fields[-1]{present};
    };
    my $append = sub ($text, $literal, $variable = 0) {
        my $field = $fields[-1];
        $field->{word} .= $text;
        my $active = $text;
        $active =~ s/\\[*?]//g if $variable;
        $field->{wildcard} = 1 if !$literal && $active =~ /[*?]/;
        $text =~ s/\\/\\\\/g;
        if ($literal) { $text =~ s/([*?])/\\$1/g }
        elsif ($variable) { $text =~ s/(\\\\)([*?])/$1\\$2/g }
        $field->{pattern} .= $text;
        $field->{present} = 1;
    };
    my %translations = map { $_->{start} => $_ } GRUB::Config::Translation::messages_in_word($raw);
    for (my $i = 0; $i < length($raw); ++$i) {
        my $c = substr($raw, $i, 1);
        if (my $segment = $translations{$i}) {
            _fail('expansion', 'unterminated translated string', $frame) if $segment->{unterminated};
            $append->($self->_translate($segment->{message}, $frame), 1);
            $i += $segment->{length} - 1;
            next;
        }
        if ($quote eq "'") {
            if ($c eq "'") { $quote = '' } else { $append->($c, 1) }
            next;
        }
        if ($c eq "'" && !$quote) { $quote = "'"; $append->('', 1); next }
        if ($c eq '"') { $quote = $quote eq '"' ? '' : '"'; $append->('', 1); next }
        if ($c eq '\\') {
            _fail('expansion', 'trailing escape', $frame) if ++$i >= length($raw);
            my $next = substr($raw, $i, 1);
            $append->('\\', 1) if $quote eq '"' && $next !~ /[\\\$"\n]/;
            $append->($next, 1) if $next ne "\n";
            next;
        }
        if ($c eq '$') {
            my $tail = substr($raw, $i + 1);
            _fail('unsupported', 'command or arithmetic substitution is not implemented', $frame)
                if $tail =~ /^\(/;
            my ($name, $length);
            if ($tail =~ /^\{([^}]+)\}/) { ($name, $length) = ($1, length($1) + 2) }
            elsif ($tail =~ /^([A-Za-z_][A-Za-z_0-9]*|[0-9]+|[?#*@])/) { ($name, $length) = ($1, length($1)) }
            else { $append->('$', 1); next }
            $i += $length;
            _fail('unsupported', 'the zero positional parameter is not implemented', $frame) if $name eq '0';
            my $params = $frame->{positional} ? $frame->{positional}{params} : [];
            my @values = $name eq '@' ? @$params
                : $name eq '*' ? ($quote ? join(' ', @$params) : @$params)
                : $name eq '#' ? ($frame->{positional} ? scalar(@$params) : '')
                : $name =~ /\A[0-9]+\z/ ? ($params->[$name - 1] // '')
                : ($self->{env}{variables}{$name} // '');
            if ($quote) {
                @values = ('') if !@values;
            } else {
                @values = map { grep { length } split /[ \t\r\n]+/, $_ } @values;
            }
            for my $index (0 .. $#values) {
                $next_field->() if $index;
                $append->($values[$index], !!$quote, 1);
            }
            next;
        }
        $append->($c, !!$quote);
    }
    _fail('expansion', 'unterminated quote', $frame) if $quote;
    my @words;
    for my $field (@fields) {
        next if !$field->{present};
        if (!$field->{wildcard} || !$self->{glob_expand}) {
            push @words, $field->{word};
            next;
        }
        my $context = bless {
            runtime => $self, phase => 'expand',
            location => { pc => $frame->{last_pc},
                ast_path => $frame->{program}{source_map}[$frame->{last_pc}]{ast_path} },
        }, 'GRUB::Config::Runtime::Context';
        my @matches;
        my $ok = eval { @matches = $self->{glob_expand}->($self->{env}, $field->{pattern}, $context); 1 };
        if (!$ok) {
            my $error = $@;
            _fail('callback', "glob_expand callback failed: $error", $frame, $error);
        }
        _fail('callback', 'glob_expand must return a list of defined non-reference strings', $frame)
            if grep { !defined($_) || ref($_) } @matches;
        push @words, @matches ? (map { "$_" } @matches) : $field->{word};
    }
    return @words;
}

sub _register_menu {
    my ($self, $record, $frame) = @_;
    my @words = map { $self->_expand($_->{raw}, $frame) } $record->{header}->@*;
    shift @words;
    my $id;
    my (@classes, @params);
    my ($users, $hotkey, $source);
    my $unrestricted = 0;
    my $has_source = 0;
    my $end_options = 0;
    while (@words) {
        my $word = shift @words;
        if ($end_options) { push @params, $word }
        elsif ($word eq '--') { $end_options = 1 }
        elsif ($word eq '--id') {
            _fail('menu', 'missing menu id', $frame) if !@words || $words[0] =~ /\A-/;
            _fail('unsupported', 'multiple menu ids are not supported', $frame) if defined $id;
            $id = shift @words;
        }
        elsif ($word =~ /\A--id=(.*)\z/) {
            _fail('unsupported', 'multiple menu ids are not supported', $frame) if defined $id;
            $id = $1;
        }
        elsif ($word eq '--class') {
            _fail('menu', 'missing menu class', $frame) if !@words || $words[0] =~ /\A-/;
            push @classes, shift @words;
        }
        elsif ($word =~ /\A--class=(.*)\z/) { push @classes, $1 }
        elsif ($word eq '--users' || $word eq '--hotkey' || $word eq '--source') {
            _fail('menu', "missing value for $word", $frame) if !@words || $words[0] =~ /\A--/;
            my $value = shift @words;
            if ($word eq '--users') { $users = $value }
            elsif ($word eq '--hotkey') { $hotkey = $value }
            else { $source = $value; $has_source = 1 }
        }
        elsif ($word =~ /\A--users=(.*)\z/) { $users = $1 }
        elsif ($word =~ /\A--hotkey=(.*)\z/) { $hotkey = $1 }
        elsif ($word =~ /\A--source=(.*)\z/) { $source = $1; $has_source = 1 }
        elsif ($word eq '--unrestricted') { $unrestricted = 1 }
        elsif ($word eq '--help' || $word eq '--usage' || $word =~ /\A-[hu]+\z/) {
            _fail('menu', "menu usage requested by $word", $frame);
        }
        else { push @params, $word }
    }
    _fail('menu', 'missing menu title', $frame) if !@params;
    _fail('menu', 'menu source and block body are mutually exclusive', $frame)
        if $has_source && exists $record->{address};
    _fail('menu', 'menu entry requires a block or --source body', $frame)
        if !$has_source && !exists $record->{address};
    my ($program, $address) = ($frame->{program}, $record->{address});
    if ($has_source) {
        my $compiled = eval {
            $program = GRUB::Config::Compiler->compile(
                GRUB::Config::Parser->parse($source)
            );
            $program = _program($program);
            1;
        };
        if (!$compiled) {
            my $error = $@;
            _fail('menu', "invalid --source body: $error", $frame, $error);
        }
        $address = $program->{entry};
    }
    my $title = $params[0];
    my $key = 'menu-' . ++$self->{env}{next_key};
    my $menu = $self->{env}{menus}{$frame->{menu}};
    my $public = { key => $key, kind => $record->{kind}, title => $title, grub_id => $id,
        index => scalar(@$menu), parent => $frame->{menu} eq 'root' ? undef : $frame->{menu},
        options => {
            class => \@classes,
            (defined($users) ? (users => $users) : ()),
            (defined($hotkey) ? (hotkey => $hotkey) : ()),
            ($unrestricted ? (unrestricted => 1) : ()),
        },
        location => { pc => $frame->{last_pc}, ast_path => $frame->{program}{source_map}[$frame->{last_pc}]{ast_path} } };
    push @$menu, $public;
    $self->{env}{bindings}{$key} = {
        program => $program, address => $address, params => \@params,
    };
}

package GRUB::Config::Runtime::Environment;

use v5.38;
use Storable qw(dclone);

sub _key {
    my ($key) = @_;
    die "invalid variable name\n" if !defined($key) || ref($key) || $key !~ /\A[A-Za-z_][A-Za-z_0-9]*\z/;
}
sub _read_key {
    my ($key) = @_;
    return if defined($key) && !ref($key) && $key eq '?';
    _key($key);
}
sub get_var { _read_key($_[1]); $_[0]{variables}{$_[1]} }
sub has_var { _read_key($_[1]); exists $_[0]{variables}{$_[1]} }
sub set_var { _key($_[1]); die "invalid variable value\n" if !defined($_[2]) || ref($_[2]); $_[0]{variables}{$_[1]} = "$_[2]" }
sub unset_var { _key($_[1]); delete $_[0]{variables}{$_[1]} }
sub get_persistent { _key($_[1]); $_[0]{persistent}{$_[1]} }
sub set_persistent { _key($_[1]); die "invalid persistent value\n" if !defined($_[2]) || ref($_[2]); $_[0]{persistent}{$_[1]} = "$_[2]" }
sub unset_persistent { _key($_[1]); delete $_[0]{persistent}{$_[1]} }
sub _translation_key { die "invalid translation key\n" if !defined($_[0]) || ref($_[0]) }
sub get_translation { _translation_key($_[1]); $_[0]{translations}{$_[1]} }
sub has_translation { _translation_key($_[1]); exists $_[0]{translations}{$_[1]} }
sub set_translation { _translation_key($_[1]); die "invalid translation value\n" if !defined($_[2]) || ref($_[2]); $_[0]{translations}{$_[1]} = "$_[2]" }
sub unset_translation { _translation_key($_[1]); delete $_[0]{translations}{$_[1]} }
sub snapshot { dclone({ variables => $_[0]{variables}, persistent => $_[0]{persistent}, translations => $_[0]{translations}, menus => $_[0]{menus} }) }

package GRUB::Config::Runtime::Context;
use v5.38;
use Storable qw(dclone);
sub interpreter { $_[0]{runtime} }
sub block { $_[0]{block} }
sub record_observation { die "observation must be a hash\n" if ref($_[1]) ne 'HASH'; push $_[0]{runtime}{env}{observations}->@*, dclone($_[1]) }
sub write_output { die "output channels are not implemented\n" }

package GRUB::Config::Runtime::MenuContext;
use v5.38;
use Storable qw(dclone);
sub path { [$_[0]{path}->@*] }
sub selector { $_[0]{selector} }
sub resolved { $_[0]{resolved} }
sub state { dclone($_[0]{state}) }

package GRUB::Config::Runtime::Error;
use v5.38;
use overload '""' => sub { $_[0]{kind} . ': ' . $_[0]{message} . "\n" }, fallback => 1;

1;

__END__

=head1 NAME

GRUB::Config::Runtime - partial GRUB-IR interpreter

=head1 VERSION

version 0.0.3

=head1 DESCRIPTION

Requires Perl 5.38. Pipelines and redirections are rejected during IR
validation because they are not supported by the upstream GRUB 2.12 grammar.
An optional C<translations> hash supplies translations for C<$"..."> words;
source handlers can update it through the shared environment's
C<set_translation> method. See C<RUNTIME.md> for interpolation and API details.
An optional C<glob_expand> callback receives an escaped, quote-aware pattern
and returns complete replacement arguments in list context. An empty list or
an absent callback retains the original expanded word. Source children inherit
the callback; no host filesystem is accessed by the runtime.
Command block arguments expose an opaque capability to the handler, which may
schedule its body with an C<execute_block> action and a continuation.
This implementation remains incomplete: some case patterns, the zero positional
parameter, substitution evaluators, and other GRUB menu options are not fully
implemented. Access-control and hotkey options are passed to the selection
callback as metadata, not enforced by this runtime. Unsupported operations raise
errors rather than guessing.
Return propagation uses compiler-emitted C<JUMP_RETURN> checks and a locally
bound execution flag shared with source children. Function completion clears
the flag; see C<RUNTIME.md> for source status and execution-scope boundaries.
It must not be used to predict a boot kernel.

=cut

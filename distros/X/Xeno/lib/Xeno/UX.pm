use v5.40;
use utf8;
use experimental qw[class];
#
class Xeno::UX v0.0.3 {
    use Scalar::Util ();
    #
    field $is_windows = ( $^O eq 'MSWin32' );
    field $ffi_backend   : param  = undef;    # undef (auto), 'win32_api', 'affix', or 'none'
    field $win32_backend : reader = 'none';
    field $win32_api = {};
    field $posix_ok  = false;
    field $orig_mode_in;
    field $orig_mode_out;
    field $orig_cp;
    field $h_in;
    field $h_out;
    field $termios;
    field $orig_lflag;
    field $raw_active    = false;
    field $in_alt_screen = false;

    # Handles
    field $in  : param = \*STDIN;
    field $out : param = \*STDOUT;
    field $err : param = \*STDERR;

    # Accessibility
    field $no_color       : reader : param = undef;
    field $ascii_mode     : reader : param = undef;
    field $spinner_frames : reader : param = undef;

    # Task Monitor State
    field $tasks                 = [];
    field $task_logs             = [];
    field $task_max_logs : param = 4;
    field $task_spinner_idx      = 0;
    field $task_rendered_lines   = 0;
    #
    field %saved_sigs;

    method _has_native_vt () {
        return true if !$is_windows;
        return true if defined $ENV{WT_SESSION}   && $ENV{WT_SESSION} ne '';
        return true if defined $ENV{ANSICON}      && $ENV{ANSICON} ne '';
        return true if defined $ENV{ConEmuANSI}   && lc( $ENV{ConEmuANSI} ) eq 'on';
        return true if defined $ENV{TERM_PROGRAM} && $ENV{TERM_PROGRAM} ne '';
        return true if defined $ENV{TERM}         && $ENV{TERM} =~ /xterm|vt100|ansi|screen|tmux|alacritty|kitty|wezterm/i;
        return false;
    }

    method _init_win32_api () {
        return false unless eval { require Win32::API; 1 };
        my $get_cp     = Win32::API->new( 'kernel32', 'UINT GetConsoleOutputCP()' );
        my $set_out_cp = Win32::API->new( 'kernel32', 'BOOL SetConsoleOutputCP(UINT wCodePageID)' );
        my $set_in_cp  = Win32::API->new( 'kernel32', 'BOOL SetConsoleCP(UINT wCodePageID)' );
        my $get_std    = Win32::API->new( 'kernel32', 'HANDLE GetStdHandle(DWORD nStdHandle)' );
        my $get_mode   = Win32::API->new( 'kernel32', 'BOOL GetConsoleMode(HANDLE hConsoleHandle, LPDWORD lpMode)' );
        my $set_mode   = Win32::API->new( 'kernel32', 'BOOL SetConsoleMode(HANDLE hConsoleHandle, DWORD dwMode)' );
        return false unless $get_cp && $set_out_cp && $set_in_cp && $get_std && $get_mode && $set_mode;
        $win32_api = {
            get_output_cp  => sub () { return $get_cp->Call() },
            set_output_cp  => sub ($cp) { return $set_out_cp->Call($cp) },
            set_input_cp   => sub ($cp) { return $set_in_cp->Call($cp) },
            get_std_handle => sub ($n) { return $get_std->Call($n) },
            get_mode       => sub ($h) {
                my $buf = pack 'L', 0;
                my $ok  = $get_mode->Call( $h, $buf );
                return $ok ? unpack( 'L', $buf ) : undef;
            },
            set_mode => sub ( $h, $m ) { return $set_mode->Call( $h, $m ) }
        };
        $win32_backend = 'win32_api';
        return true;
    }

    method _init_affix () {
        return false unless eval { require Affix; 1 };
        my $k32 = eval { Affix::load_library('kernel32.dll') };
        return false unless defined $k32;
        my ( $get_cp, $set_out_cp, $set_in_cp, $get_std, $get_mode, $set_mode );
        my $ok = eval {
            my $handle_t = Affix::Pointer( [ Affix::Void() ] );
            my $dword_p  = Affix::Pointer( [ Affix::UInt32() ] );
            $get_cp     = Affix::wrap( $k32, 'GetConsoleOutputCP', [],                             Affix::UInt32() );
            $set_out_cp = Affix::wrap( $k32, 'SetConsoleOutputCP', [ Affix::UInt32() ],            Affix::Int() );
            $set_in_cp  = Affix::wrap( $k32, 'SetConsoleCP',       [ Affix::UInt32() ],            Affix::Int() );
            $get_std    = Affix::wrap( $k32, 'GetStdHandle',       [ Affix::SInt32() ],            $handle_t );
            $get_mode   = Affix::wrap( $k32, 'GetConsoleMode',     [ $handle_t, $dword_p ],        Affix::Int() );
            $set_mode   = Affix::wrap( $k32, 'SetConsoleMode',     [ $handle_t, Affix::UInt32() ], Affix::Int() );
            1;
        };
        return false unless $ok && $get_cp && $set_out_cp && $set_in_cp && $get_std && $get_mode && $set_mode;
        $win32_api = {
            get_output_cp  => sub () { return $get_cp->() },
            set_output_cp  => sub ($cp) { return $set_out_cp->($cp) },
            set_input_cp   => sub ($cp) { return $set_in_cp->($cp) },
            get_std_handle => sub ($n) { return $get_std->($n) },
            get_mode       => sub ($h) { my $m = 0; return $get_mode->( $h, \$m ) ? $m : undef },
            set_mode       => sub ( $h, $m ) { return $set_mode->( $h, $m ) }
        };
        $win32_backend = 'affix';
        return true;
    }

    method _init_console_backend () {
        if ($is_windows) {
            my $want = lc( $ffi_backend // 'auto' );
            if ( $want eq 'none' ) {
                $win32_backend = 'none';
            }
            elsif ( $want eq 'affix' ) {
                $self->_init_affix();
            }
            elsif ( $want eq 'win32_api' ) {
                $self->_init_win32_api();
            }
            else {
                $self->_init_affix() || $self->_init_win32_api();
            }
            if ( $win32_backend ne 'none' && -t $in && -t $out ) {
                state $cp_done = 0;
                if ( !$cp_done ) {
                    $cp_done = 1;
                    $orig_cp = $win32_api->{get_output_cp}->();
                    $win32_api->{set_output_cp}->(65001);
                    $win32_api->{set_input_cp}->(65001);
                }
            }
        }
        else {
            $posix_ok = eval { require POSIX; 1 } ? true : false;
        }
    }
    ADJUST {
        $self->_init_console_backend();
        my $env_no_color = ( exists $ENV{NO_COLOR}    && length( $ENV{NO_COLOR} ) > 0 )    || ( ( $ENV{TERM} // '' ) eq 'dumb' );
        my $force_color  = ( exists $ENV{FORCE_COLOR} && length( $ENV{FORCE_COLOR} ) > 0 ) || ( exists $ENV{CLICOLOR_FORCE} && $ENV{CLICOLOR_FORCE} );
        if ( !defined $no_color ) {
            if ($env_no_color) {
                $no_color = true;
            }
            elsif ( $is_windows && $win32_backend eq 'none' && !$self->_has_native_vt() && !$force_color ) {

                # Legacy cmd.exe without Win32::API/Affix cannot enable ENABLE_VIRTUAL_TERMINAL_PROCESSING
                $no_color = true;
            }
            else {
                $no_color = false;
            }
        }
        if ( !defined $ascii_mode ) {
            if ( $ENV{XENO_ASCII} ) {
                $ascii_mode = true;
            }
            elsif ($is_windows) {
                $ascii_mode = ( $win32_backend eq 'none' && !$self->_has_native_vt() ) ? true : false;
            }
            else {
                $ascii_mode = ( ( $ENV{LANG} // '' ) !~ /utf-?8/i && ( $ENV{LC_ALL} // '' ) !~ /utf-?8/i ) ? true : false;
            }
        }
        $spinner_frames //= $ascii_mode ? [ '[ - ]', '[ \\ ]', '[ | ]', '[ / ]' ] : [ '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' ];
        if ( -t $out ) {
            binmode $out, ':encoding(UTF-8)' unless grep {/utf-?8/i} eval { PerlIO::get_layers($out) };
        }
        if ( -t $err ) {
            binmode $err, ':encoding(UTF-8)' unless grep {/utf-?8/i} eval { PerlIO::get_layers($err) };
        }
        $out->autoflush(1);
        $err->autoflush(1);
    }
    method DESTROY          { $self->cleanup_process }
    method bold($s)         { $no_color                                                  ? $s   : "\e[1m$s\e[0m" }
    method dim($s)          { $no_color                                                  ? $s   : "\e[2m$s\e[0m" }
    method rev($s)          { $no_color                                                  ? $s   : "\e[7m$s\e[0m" }
    method red($s)          { $no_color                                                  ? $s   : "\e[31m$s\e[0m" }
    method green($s)        { $no_color                                                  ? $s   : "\e[32m$s\e[0m" }
    method yellow($s)       { $no_color                                                  ? $s   : "\e[33m$s\e[0m" }
    method magenta($s)      { $no_color                                                  ? $s   : "\e[35m$s\e[0m" }
    method cyan($s)         { $no_color                                                  ? $s   : "\e[36m$s\e[0m" }
    method gray($s)         { $no_color                                                  ? $s   : "\e[90m$s\e[0m" }
    method is_ci()          { ( exists $ENV{CI} || exists $ENV{CONTINUOUS_INTEGRATION} ) ? true : false }
    method is_tty()         { ( -t $in && -t $out && !$self->is_ci() )                   ? true : false }
    method supports_raw()   { $is_windows                                                ? ( $win32_backend ne 'none' ? true : false ) : $posix_ok }
    method is_interactive() { ( $self->is_tty() && $self->supports_raw() && !$ENV{XENO_NONINTERACTIVE} ) ? true                        : false }

    method get_size() {
        my ( $rows, $cols ) = !$is_windows && qx[stty size 2>/dev/null] =~ /^(\d+)\s+(\d+)$/ ? ( $1, $2 ) : ( 24, 80 );
        $rows = $ENV{LINES}   if defined $ENV{LINES}   && $ENV{LINES}   =~ /^\d+$/;
        $cols = $ENV{COLUMNS} if defined $ENV{COLUMNS} && $ENV{COLUMNS} =~ /^\d+$/;
        return ( $rows, $cols );
    }
    method show_cursor() { print {$out} "\e[?25h" if $self->is_interactive(); }
    method hide_cursor() { print {$out} "\e[?25l" if $self->is_interactive(); }

    method enter_alt_screen() {
        return if $in_alt_screen || !$self->is_interactive();
        print {$out} "\e[?1049h\e[H";
        $in_alt_screen = 1;
    }

    method leave_alt_screen() {
        return if !$in_alt_screen;
        print {$out} "\e[?1049l";
        $in_alt_screen = 0;
    }

    method enable_raw() {
        if ( !$raw_active ) {
            my $weak = $self;
            Scalar::Util::weaken($weak);
            for my $sig (qw[INT TERM HUP]) {
                $saved_sigs{$sig} = $SIG{$sig} unless exists $saved_sigs{$sig};
                my $code = $sig eq 'INT' ? 130 : $sig eq 'TERM' ? 143 : 129;
                $SIG{$sig} = sub { $weak->cleanup_process() if $weak; exit $code; };
            }
        }
        return if $raw_active || !$self->is_interactive();
        if ($is_windows) {
            return if $win32_backend eq 'none';
            $h_in  = $win32_api->{get_std_handle}->(-10);
            $h_out = $win32_api->{get_std_handle}->(-11);
            return unless defined($h_in) && defined($h_out);
            $orig_mode_in  = $win32_api->{get_mode}->($h_in);
            $orig_mode_out = $win32_api->{get_mode}->($h_out);
            return unless defined($orig_mode_in) && defined($orig_mode_out);
            my $raw_in  = ( $orig_mode_in & ~( 0x0002 | 0x0004 ) ) | 0x0200;
            my $raw_out = $orig_mode_out | 0x0004;
            $win32_api->{set_mode}->( $h_in,  $raw_in );
            $win32_api->{set_mode}->( $h_out, $raw_out );
        }
        else {
            return unless $posix_ok;
            $termios = POSIX::Termios->new;
            $termios->getattr( fileno $in );
            $orig_lflag = $termios->getlflag;
            $termios->setlflag( $orig_lflag & ~( POSIX::ECHO() | POSIX::ICANON() ) );
            $termios->setattr( fileno $in, POSIX::TCSANOW() );
        }
        $self->hide_cursor();
        $raw_active = 1;
    }

    method restore() {
        $self->leave_alt_screen();
        $self->show_cursor();
        if ($is_windows) {
            if ( $win32_backend ne 'none' && defined $orig_mode_in && defined $orig_mode_out ) {
                $win32_api->{set_mode}->( $h_in,  $orig_mode_in );
                $win32_api->{set_mode}->( $h_out, $orig_mode_out );
            }
        }
        elsif ( defined $termios && $raw_active ) {
            $termios->setlflag($orig_lflag);
            $termios->setattr( fileno($in), POSIX::TCSANOW() );
        }
        for my $sig ( keys %saved_sigs ) {
            my $prev = delete $saved_sigs{$sig};
            if ( defined $prev ) { $SIG{$sig} = $prev }
            else                 { delete $SIG{$sig} }
        }
        $raw_active = 0;
    }

    method cleanup_process() {
        $self->restore();
        if ( $is_windows && $win32_backend ne 'none' && defined $orig_cp ) {
            $win32_api->{set_output_cp}->($orig_cp);
            $win32_api->{set_input_cp}->($orig_cp);
        }
    }

    method read_key( $timeout = undef ) {
        my $rin = '';
        vec( $rin, fileno $in, 1 ) = 1;
        if ( defined $timeout ) {
            my $found = select( my $rout = $rin, undef, undef, $timeout );
            return undef unless $found;
        }
        sysread $in, my ($char), 1;
        return undef unless defined $char && length($char);
        if ( $char eq "\e" ) {
            my $rin2 = '';
            vec( $rin2, fileno $in, 1 ) = 1;
            if ( select( my $rout2 = $rin2, undef, undef, 0.04 ) ) {
                sysread $in, my ($c2), 1;
                if ( $c2 eq '[' ) {
                    sysread $in, my ($c3), 1;
                    return 'UP'    if $c3 eq 'A';
                    return 'DOWN'  if $c3 eq 'B';
                    return 'RIGHT' if $c3 eq 'C';
                    return 'LEFT'  if $c3 eq 'D';
                }
            }
            return 'ESC';
        }
        return 'ENTER'     if $char eq "\n"   || $char eq "\r";
        return 'BACKSPACE' if $char eq "\x7f" || $char eq "\x08";
        return 'TAB'       if $char eq "\t";
        return 'SPACE'     if $char eq ' ';
        return 'CTRL_C'    if $char eq "\x03";
        my $byte  = ord $char;
        my $extra = 0;
        if    ( ( $byte & 0xE0 ) == 0xC0 ) { $extra = 1; }
        elsif ( ( $byte & 0xF0 ) == 0xE0 ) { $extra = 2; }
        elsif ( ( $byte & 0xF8 ) == 0xF0 ) { $extra = 3; }

        if ( $extra > 0 ) {
            sysread $in, my ($tail), $extra;
            my $seq = $char . $tail;
            utf8::decode($seq);
            return $seq;
        }
        return $char;
    }

    method sym($name) {
        state $palette = {
            branch_item => $ascii_mode ? '|-- ' : '├── ',
            branch_last => $ascii_mode ? '\-- ' : '└── ',
            branch_vert => $ascii_mode ? '|   ' : '│   ',
            branch_none => '    ',
            node_open   => $ascii_mode ? '[-] '  : '▾ ',
            node_close  => $ascii_mode ? '[+] '  : '▸ ',
            node_leaf   => $ascii_mode ? ' *  '  : ' • ',
            pass_icon   => $ascii_mode ? '[OK] ' : '✔',
            fail_icon   => $ascii_mode ? '[ERR]' : '✖',
            wait_icon   => $ascii_mode ? '[-]'   : '•',
            rule_char   => $ascii_mode ? '-'     : '─',
            scroll_up   => $ascii_mode ? '^'     : '▲',
            scroll_down => $ascii_mode ? 'v'     : '▼'
        };
        return $palette->{$name} // '?';
    }

    method ask_bool( $prompt, $default = true ) {
        return $default unless $self->is_tty();
        my $hint = $default ? '[Y/n]' : '[y/N]';

        # Plain-text cooked line fallback when raw FFI / termios is unavailable
        if ( !$self->supports_raw() ) {
            printf {$out} '%s %s ', $prompt, $self->gray($hint);
            my $line = <$in>;
            return $default unless defined $line;
            $line = trim($line);
            return $default if $line eq '';
            return true     if $line =~ /\A(?:y|yes|1|true)\z/i;
            return false    if $line =~ /\A(?:n|no|0|false)\z/i;
            return $default;
        }
        $self->enable_raw();
        $self->hide_cursor();
        printf {$out} '%s %s ', $prompt, $self->gray($hint);
        while (1) {
            my $k = $self->read_key();
            if ( !defined $k ) {
                print {$out} $default ? "yes\n" : "no\n";
                return $default;
            }
            exit 1 if $k eq 'CTRL_C';
            if ( $k eq 'ENTER' ) {
                print {$out} $default ? "yes\n" : "no\n";
                return $default;
            }
            elsif ( lc $k eq 'y' ) {
                print {$out} "yes\n";
                return true;
            }
            elsif ( lc $k eq 'n' ) {
                print {$out} "no\n";
                return false;
            }
        }
    }

    method ask_string( $prompt, $default = '' ) {
        return $default unless $self->is_tty();

        # Plain-text cooked line fallback
        if ( !$self->supports_raw() ) {
            print {$out} length($default) ? "$prompt [$default]: " : "$prompt: ";
            my $line = <$in>;
            return $default unless defined $line;
            $line =~ s/\r?\n\z//;
            return length($line) ? $line : $default;
        }
        $self->enable_raw();
        my $buffer     = '';
        my $cursor_pos = 0;
        my $render     = sub {
            my $buf = "\e[?25l\r\e[2K" . $self->bold($prompt) . ': ';
            if ( length($buffer) == 0 && length($default) > 0 ) {
                $buf .= $self->gray($default) . "\e[" . length($default) . 'D';
            }
            else {
                $buf .= $buffer;
                my $shift = length($buffer) - $cursor_pos;
                $buf .= "\e[${shift}D" if $shift > 0;
            }
            $buf .= "\e[?25h";
            print {$out} $buf;
        };
        $render->();
        while (1) {
            my $k = $self->read_key();
            if ( !defined $k ) {
                $self->hide_cursor();
                my $res = length($buffer) ? $buffer : $default;
                print {$out} "\r\e[2K" . $self->bold($prompt) . ': ' . $self->green($res) . "\n";
                return $res;
            }
            exit 1 if $k eq 'CTRL_C';
            if ( $k eq 'ENTER' ) {
                $self->hide_cursor();
                my $res = length($buffer) ? $buffer : $default;
                print {$out} "\r\e[2K" . $self->bold($prompt) . ': ' . $self->green($res) . "\n";
                return $res;
            }
            elsif ( $k eq 'LEFT' ) {
                $cursor_pos-- if $cursor_pos > 0;
            }
            elsif ( $k eq 'RIGHT' ) {
                $cursor_pos++ if $cursor_pos < length($buffer);
            }
            elsif ( $k eq 'BACKSPACE' ) {
                if ( $cursor_pos > 0 ) {
                    substr $buffer, $cursor_pos - 1, 1, '';
                    $cursor_pos--;
                }
            }
            elsif ( $k eq 'SPACE' || ( length($k) == 1 && ord($k) >= 32 ) ) {
                my $char_to_insert = ( $k eq 'SPACE' ) ? ' ' : $k;
                substr $buffer, $cursor_pos, 0, $char_to_insert;
                $cursor_pos++;
            }
            $render->();
        }
    }

    method select( $title, @options ) {
        return undef       unless @options;
        return $options[0] unless $self->is_tty();

        # Plain-text numbered menu fallback
        if ( !$self->supports_raw() ) {
            say {$out} $self->bold($title);
            for my $i ( 0 .. $#options ) {
                printf {$out} "  %d) %s\n", $i + 1, $options[$i];
            }
            printf {$out} "Select [1-%d] (default 1): ", scalar(@options);
            my $line = <$in>;
            return $options[0] unless defined $line;
            $line = trim($line);
            return $options[ $line - 1 ] if $line =~ /\A\d+\z/ && $line >= 1 && $line <= @options;
            return $options[0];
        }
        $self->enable_raw();
        $self->hide_cursor();
        my $selected = 0;
        my $lines    = scalar @options;
        print {$out} $self->bold($title) . "\n" . ( "\n" x $lines );
        while (1) {
            print {$out} "\e[${lines}A";
            for my $i ( 0 .. $#options ) {
                print {$out} "\r\e[2K";
                my $opt_str = sprintf '  %-30s', $options[$i];
                say {$out} $i == $selected ? $self->cyan('>') . ' ' . $self->rev($opt_str) : '  ' . $self->gray( $options[$i] );
            }
            my $k = $self->read_key();
            last unless defined $k;
            exit 1 if $k eq 'CTRL_C';
            if ( $k eq 'UP' ) {
                $selected = ( $selected - 1 ) % @options;
            }
            elsif ( $k eq 'DOWN' ) {
                $selected = ( $selected + 1 ) % @options;
            }
            elsif ( $k eq 'ENTER' ) {
                return $options[$selected];
            }
        }
    }

    method toggle_tree( $title, $input_items ) {

        # Normalize input (Determine format once at root level)
        my $is_nested_input = grep { exists $_->{children} } @$input_items;
        my sub process_nested ( $items, $parent_id = undef ) {
            my @res;
            for my $it (@$items) {
                my $node = {%$it};
                $node->{depends_on} //= $parent_id if defined $parent_id;
                $node->{children} = $it->{children} && ref( $it->{children} ) eq 'ARRAY' ? [ __SUB__->( $it->{children}, $node->{id} ) ] : [];
                push @res, $node;
            }
            return @res;
        }
        my sub process_flat ($items) {
            my %nodes = map { $_->{id} => { %$_, children => [] } } @$items;
            my @roots;
            for my $it (@$items) {
                my $id = $it->{id};
                if ( my $pid = $it->{depends_on} ) {
                    if ( $nodes{$pid} ) {
                        push @{ $nodes{$pid}{children} }, $nodes{$id};
                    }
                    else {
                        push @roots, $nodes{$id};
                    }
                }
                else {
                    push @roots, $nodes{$id};
                }
            }
            return @roots;
        }
        my @tree = $is_nested_input ? process_nested($input_items) : process_flat($input_items);
        my sub flatten_tree ( $node, $prefix = '', $is_last = 1, $is_root = 1 ) {
            my @flat;
            my $branch       = '';
            my $child_prefix = $prefix;
            if ( !$is_root ) {
                $branch = $is_last ? $self->sym('branch_last') : $self->sym('branch_item');
                $child_prefix .= $is_last ? $self->sym('branch_none') : $self->sym('branch_vert');
            }
            push @flat, { node => $node, prefix => $prefix . $branch };
            my $children = $node->{children} // [];
            for my $i ( 0 .. $#$children ) {
                my $last = ( $i == $#$children );
                push @flat, __SUB__->( $children->[$i], $child_prefix, $last, 0 );
            }
            return @flat;
        }
        my @entries    = map { flatten_tree( $tree[$_], '', ( $_ == $#tree ), 1 ) } 0 .. $#tree;
        my @flat_nodes = map { $_->{node} } @entries;
        my %node_map   = map { $_->{id} => $_ } @flat_nodes;
        my $is_active;
        $is_active = sub ($node) {
            return 0 unless $node->{val};
            if ( my $pid = $node->{depends_on} ) {
                my $parent = $node_map{$pid};
                return 0 if !$parent || !$is_active->($parent);
            }
            return 1;
        };
        my sub is_disabled ($node) {
            if ( my $pid = $node->{depends_on} ) {
                my $parent = $node_map{$pid};
                return 1 if !$parent || !$is_active->($parent);
            }
            return 0;
        }
        return { map { $_->{id} => $is_active->($_) } @flat_nodes } unless $self->is_tty();

        # Plain-text cooked toggle menu fallback
        if ( !$self->supports_raw() ) {
            while (1) {
                say {$out} $self->bold($title);
                for my $i ( 0 .. $#entries ) {
                    my $entry    = $entries[$i];
                    my $node     = $entry->{node};
                    my $disabled = is_disabled($node);
                    my $box      = $disabled ? '[-]'                             : ( $node->{val} ? '[x]' : '[ ]' );
                    my $extra    = $disabled ? " (requires $node->{depends_on})" : '';
                    printf {$out} "  %2d) %s%s %s%s\n", $i + 1, $entry->{prefix}, $box, $node->{label}, $extra;
                }
                print {$out} "Enter number(s) to toggle, or press Enter to confirm: ";
                my $line = <$in>;
                last unless defined $line;
                $line = trim($line);
                last if $line eq '';
                for my $tok ( split /[\s,]+/, $line ) {
                    next unless $tok =~ /\A\d+\z/ && $tok >= 1 && $tok <= @entries;
                    my $cur = $entries[ $tok - 1 ]{node};
                    $cur->{val} = $cur->{val} ? 0 : 1 unless is_disabled($cur);
                }
            }
            return { map { $_->{id} => $is_active->($_) } @flat_nodes };
        }
        $self->enable_raw();
        $self->hide_cursor();
        my $selected = 0;
        my $lines    = scalar @entries;
        print {$out} $self->bold($title) . ' ' . $self->gray('(SPACE toggles, ENTER confirms)') . ( "\n" x ( $lines + 1 ) );
        if ( is_disabled( $entries[$selected]{node} ) ) {
            for my $i ( 0 .. $#entries ) {
                if ( !is_disabled( $entries[$i]{node} ) ) {
                    $selected = $i;
                    last;
                }
            }
        }
        while (1) {
            print {$out} "\e[${lines}A";
            for my $i ( 0 .. $#entries ) {
                my $entry    = $entries[$i];
                my $node     = $entry->{node};
                my $disabled = is_disabled($node);
                my $box      = $node->{val}        ? $self->green('[x]') : '[ ]';
                my $pointer  = ( $i == $selected ) ? $self->cyan('>')    : ' ';
                print {$out} "\r\e[2K$pointer ";
                if ($disabled) {
                    say {$out} $entry->{prefix} . $self->gray("[-] $node->{label} (requires $node->{depends_on})");
                }
                else {
                    my $lbl = ( $i == $selected ) ? $self->bold( $node->{label} ) : $node->{label};
                    say {$out} "$entry->{prefix}$box $lbl";
                }
            }
            my $k = $self->read_key();
            last unless defined $k;
            exit 1 if $k eq 'CTRL_C';
            if ( $k eq 'UP' ) {
                my $next = $selected;
                for ( 1 .. $#entries ) {
                    $next = ( $next - 1 ) % @entries;
                    if ( !is_disabled( $entries[$next]{node} ) ) {
                        $selected = $next;
                        last;
                    }
                }
            }
            elsif ( $k eq 'DOWN' ) {
                my $next = $selected;
                for ( 1 .. $#entries ) {
                    $next = ( $next + 1 ) % @entries;
                    if ( !is_disabled( $entries[$next]{node} ) ) {
                        $selected = $next;
                        last;
                    }
                }
            }
            elsif ( $k eq 'SPACE' ) {
                my $cur = $entries[$selected]{node};
                $cur->{val} = $cur->{val} ? 0 : 1 unless is_disabled($cur);
            }
            elsif ( $k eq 'ENTER' ) {
                return { map { $_->{id} => $is_active->($_) } @flat_nodes };
            }
        }
    }

    method _flatten_deps( $node, $prefix = '', $is_last = 1, $is_root = 1 ) {
        my @list;
        my $has_children = ( $node->{deps} && @{ $node->{deps} } > 0 );
        $node->{collapsed} //= 0;
        my $branch       = '';
        my $child_prefix = $prefix;
        if ( !$is_root ) {
            $branch = $is_last ? $self->sym('branch_last') : $self->sym('branch_item');
            $child_prefix .= $is_last ? $self->sym('branch_none') : $self->sym('branch_vert');
        }
        push @list, { node => $node, prefix => $prefix . $branch, has_children => $has_children };
        if ( $has_children && !$node->{collapsed} ) {
            my $children = $node->{deps};
            for my $i ( 0 .. $#$children ) {
                my $last = ( $i == $#$children );
                push @list, $self->_flatten_deps( $children->[$i], $child_prefix, $last, 0 );
            }
        }
        return @list;
    }

    method show_deps( $root, $use_alt = 0 ) {
        return 1 unless $self->is_tty();
        my %counts = ( install => 0, upgrade => 0, installed => 0 );
        my @queue  = ($root);
        while (@queue) {
            my $n  = shift @queue;
            my $st = lc( $n->{status} // 'install' );
            $counts{$st}++ if exists $counts{$st};
            push @queue, @{ $n->{deps} // [] };
        }
        my $summary = sprintf '%s (%d to install, %d to upgrade, %d cached/system)', $self->bold( "Plan for " . $self->cyan( $root->{name} ) ),
            $counts{install}, $counts{upgrade}, $counts{installed};

        # Plain-text fallback when raw FFI / termios is unavailable
        if ( !$self->supports_raw() ) {
            say {$out} $summary;
            for my $entry ( $self->_flatten_deps($root) ) {
                my $n  = $entry->{node};
                my $st = lc( $n->{status} // 'install' );
                my $badge
                    = $st eq 'install' ? '[INSTALL]' :
                    $st eq 'upgrade'   ? '[UPGRADE]' :
                    $st eq 'installed' ? '[CACHED]' :
                    $st eq 'system'    ? '[SYSTEM]' :
                    "[$st]";
                printf {$out} "  %-32s %-12s %-8s %-14s %s\n", $entry->{prefix} . $n->{name}, ( $n->{version} // 'latest' ),
                    ( $n->{type} // 'local' ), ( $n->{source} // 'default' ), $badge;
            }
            return $self->ask_bool( 'Continue?', true ) ? 1 : 0;
        }
        $self->enter_alt_screen() if $use_alt;
        $self->enable_raw();
        $self->hide_cursor();
        my $selected       = 0;
        my $scroll_offset  = 0;
        my $rendered_lines = 0;
        my $show_details   = 1;

        while (1) {
            my @flat = $self->_flatten_deps($root);
            $selected = $#flat if $selected > $#flat;
            $selected = 0      if $selected < 0;
            my ( $term_rows, $term_cols ) = $self->get_size();
            my $fixed_overhead = $show_details                        ? 11                               : 6;
            my $max_window     = $term_rows > ( $fixed_overhead + 4 ) ? ( $term_rows - $fixed_overhead ) : 6;
            if ( $selected < $scroll_offset ) {
                $scroll_offset = $selected;
            }
            elsif ( $selected >= $scroll_offset + $max_window ) {
                $scroll_offset = $selected - $max_window + 1;
            }
            if ( $#flat < $max_window ) {
                $scroll_offset = 0;
            }
            elsif ( $scroll_offset + $max_window > scalar(@flat) ) {
                $scroll_offset = scalar(@flat) - $max_window;
                $scroll_offset = 0 if $scroll_offset < 0;
            }
            if ( $rendered_lines > 0 && !$use_alt ) {
                print {$out} "\e[${rendered_lines}A";
            }
            elsif ($use_alt) {
                print {$out} "\e[H";
            }
            my $lines_drawn = 0;
            say {$out} "\r\e[2K$summary";
            say {$out} "\r\e[2K" . $self->gray( sprintf '  %-30s %-12s %-8s %-16s %s', qw[PACKAGE VERSION TYPE SOURCE STATUS] );
            say {$out} "\r\e[2K" . $self->gray( $self->sym('rule_char') x 80 );
            $lines_drawn += 3;
            my $end_idx = ( $scroll_offset + $max_window - 1 ) < $#flat ? ( $scroll_offset + $max_window - 1 ) : $#flat;
            for my $i ( $scroll_offset .. $end_idx ) {
                my $entry  = $flat[$i];
                my $n      = $entry->{node};
                my $is_sel = ( $i == $selected );
                my $icon
                    = $entry->{has_children} ? ( $n->{collapsed} ? $self->sym('node_close') : $self->sym('node_open') ) : $self->sym('node_leaf');
                my $pkg_col = $entry->{prefix} . $icon . $n->{name};
                $pkg_col = substr( $pkg_col, 0, 27 ) . "..." if length($pkg_col) > 30;
                my $st = lc( $n->{status} // 'install' );
                my $badge
                    = $st eq 'install' ? $self->green('[INSTALL]') :
                    $st eq 'upgrade'   ? $self->yellow('[UPGRADE]') :
                    $st eq 'installed' ? $self->gray('[CACHED]') :
                    $st eq 'system'    ? $self->magenta('[SYSTEM]') :
                    '[' . $st . ']';
                my $type_str = sprintf '%-8s', $n->{type} // 'local';
                $type_str = ( $n->{type} // '' ) eq 'system' ? $self->magenta($type_str) : $self->cyan($type_str);
                my $cell = sprintf '  %-30s', $pkg_col;
                print {$out} "\r\e[2K" . ( $is_sel ? $self->rev($cell) : $cell );
                printf {$out} " %-12s %s %-16s %s\n", $n->{version} // 'latest', $type_str, $n->{source} // 'default', $badge;
                $lines_drawn++;
            }
            my $above      = $scroll_offset;
            my $below      = $#flat - $end_idx;
            my $scroll_msg = '';
            $scroll_msg .= $self->sym('scroll_up') . " $above more above  " if $above > 0;
            $scroll_msg .= $self->sym('scroll_down') . " $below more below" if $below > 0;
            say {$out} "\r\e[2K" . $self->dim( '  ' . $scroll_msg );
            $lines_drawn++;

            if ( $show_details && @flat ) {
                my $cur        = $flat[$selected]->{node};
                my @prereqs    = map { $_->{name} } @{ $cur->{deps} // [] };
                my $prereq_str = @prereqs ? join( ', ', @prereqs ) : 'none';
                say {$out} "\r\e[2K" . $self->gray( $self->sym('rule_char') x 80 );
                printf {$out} "\r\e[2K  %s (%s)\n", $self->bold( "Details: " . $self->cyan( $cur->{name} ) ),
                    ( $cur->{license} // 'Proprietary / Unknown' );
                printf {$out} "\r\e[2K    %s %-18s %s %-20s %s %s\n", $self->gray("Required:"), ( $cur->{req_version} // '*' ),
                    $self->gray('Source:'), ( $cur->{source} // 'repo' ), $self->gray('Size:'), ( $cur->{size} // 'n/a' );
                printf {$out} "\r\e[2K    %s %s\n", $self->gray('Prereqs:'), $prereq_str;
                $lines_drawn += 4;
            }
            say {$out} "\r\e[2K" . $self->gray( $self->sym('rule_char') x 80 );
            say {$out} "\r\e[2K " . $self->gray('[↑/↓] Navigate  [SPACE] Toggle  [c/ENTER] Continue  [d] Details  [q] Abort');
            $lines_drawn += 2;
            if ( $rendered_lines > $lines_drawn ) {
                my $diff = $rendered_lines - $lines_drawn;
                say   {$out} "\r\e[2K" for 1 .. $diff;
                print {$out} "\e[${diff}A";
            }
            $rendered_lines = $lines_drawn;
            my $k = $self->read_key();
            last unless defined $k;
            exit 1 if $k eq 'CTRL_C';
            if ( $k eq 'UP' ) {
                $selected--;
            }
            elsif ( $k eq 'DOWN' ) {
                $selected++;
            }
            elsif ( $k eq 'SPACE' ) {
                my $cur = $flat[$selected];
                $cur->{node}{collapsed} = !$cur->{node}{collapsed} if $cur->{has_children};
            }
            elsif ( $k eq 'LEFT' ) {
                my $cur = $flat[$selected];
                $cur->{node}{collapsed} = 1 if $cur->{has_children} && !$cur->{node}{collapsed};
            }
            elsif ( $k eq 'RIGHT' ) {
                my $cur = $flat[$selected];
                $cur->{node}{collapsed} = 0 if $cur->{has_children} && $cur->{node}{collapsed};
            }
            elsif ( $k eq 'd' ) {
                $show_details = !$show_details;
            }
            elsif ( $k eq 'c' || $k eq 'ENTER' ) {
                $self->leave_alt_screen() if $use_alt;
                say {$out} '';
                return 1;
            }
            elsif ( $k eq 'q' || $k eq 'ESC' ) {
                $self->leave_alt_screen() if $use_alt;
                say {$out} '';
                return 0;
            }
        }
    }

    method task_reset() {
        $tasks               = [];
        $task_logs           = [];
        $task_spinner_idx    = 0;
        $task_rendered_lines = 0;
    }

    method task_add( $id, $label ) {
        push @$tasks, { id => $id, label => $label, status => 'wait', detail => '' };
    }

    method task_update( $id, $status, $detail = '' ) {
        for my $t (@$tasks) {
            if ( $t->{id} eq $id ) {
                if ( !$self->is_interactive() ) {
                    my $tag
                        = $status eq 'pass' ? $self->green( $self->sym('pass_icon') ) :
                        $status eq 'fail'   ? $self->red( $self->sym('fail_icon') ) :
                        $status eq 'run'    ? $self->yellow('[RUN]') :
                        '[WAIT]';
                    say {$out} "$tag $t->{label} $detail";
                }
                $t->{status} = $status;
                $t->{detail} = $detail;
                return;
            }
        }
    }

    method task_log($msg) {
        if ( !$self->is_interactive() ) {
            say {$out} '    ' . ( $ascii_mode ? '>> ' : '» ' ) . $msg;
            return;
        }
        push @$task_logs, $msg;
        shift @$task_logs if scalar(@$task_logs) > $task_max_logs;
    }

    method task_render() {
        return unless $self->is_interactive();
        print {$out} "\e[${task_rendered_lines}A" if $task_rendered_lines > 0;
        my $lines_drawn = 0;
        my $frames      = $self->spinner_frames();
        $task_spinner_idx = ( $task_spinner_idx + 1 ) % scalar(@$frames);
        my $spin = $frames->[$task_spinner_idx];
        for my $t (@$tasks) {
            print {$out} "\r\e[2K";
            if ( $t->{status} eq 'run' ) {
                say {$out} '  ' . $self->yellow($spin) . " $t->{label} " . $self->gray( $t->{detail} );
            }
            elsif ( $t->{status} eq 'pass' ) {
                say {$out} '  ' . $self->green( $self->sym('pass_icon') ) . " $t->{label} " . $self->green( $t->{detail} );
            }
            elsif ( $t->{status} eq 'fail' ) {
                say {$out} '  ' . $self->red( $self->sym('fail_icon') ) . " $t->{label} " . $self->red( $t->{detail} );
            }
            else {
                say {$out} '  ' . $self->gray( $self->sym('wait_icon') . " $t->{label}" );
            }
            $lines_drawn++;
        }
        say {$out} "\r\e[2K" . $self->gray( $self->sym('rule_char') x 60 );
        $lines_drawn++;
        for my $i ( 0 .. $task_max_logs - 1 ) {
            print {$out} "\r\e[2K";
            if ( $i < scalar(@$task_logs) ) {
                print {$out} '  ' . $self->dim("» $task_logs->[$i]") . "\n";
            }
            else {
                print {$out} "\n";
            }
            $lines_drawn++;
        }
        $task_rendered_lines = $lines_drawn;
    }

    method task_finish () {
        return unless $self->is_interactive;
        print {$out} "\n";    # Print a clean newline past the bottom of the monitor
        $task_rendered_lines = 0;
    }

    method task_pause () {
        return unless $self->is_interactive && $task_rendered_lines > 0;
        print {$out} "\e[${task_rendered_lines}A\e[J";
        $task_rendered_lines = 0;
    }
};
#
1;

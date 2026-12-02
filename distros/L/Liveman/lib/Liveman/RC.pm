package Liveman::RC;
# Создаёт/читает livemanrc.md

use common::sense;

use File::Slurper qw/read_text write_text/;

# Конструктор
sub new {
	my $cls = shift;
	
	bless {
		livemanrc => "livemanrc.md",
		option => {
			'with-version' => 0,
			'without-diff' => 0,
			'harhess' => 'yath',
			'harness-options' => '',
		},
		remark => {
			'with-version' => 'Adds version to `requires` by outputting `-D`/`--cpanfile` and `-d`/`--diff-cpanfile`',
			'without-diff' => 'Generate tests without `String::Diff`/`Data::Dumper`/`Term::ANSIColor` helpers. Assertions use plain `Test::More` (`is`, `like`, `ok`) without diff diagnostics',
			'harhess' => 'Test harness: `prove` or `yath` (`-p`/`--prove` and `-y`/`--yath`)',
			'harness-options' => 'Extra command line options for the harness (`-O`/`--options`)',
		},
		@_
	}, ref $cls || $cls;
}

sub livemanrc { shift->{livemanrc} }

# Загружает livemanrc.md
sub load {
	my ($self) = @_;
	
	if(-f $self->livemanrc) {
		my $f;
		open $f, "<:encoding(UTF-8)", $self->livemanrc or die "Not open $self->{livemanrc}: $!";
		while(<$f>) {
			if(/^# OPTIONS\s*$/ .. /^#[\ \t]*$/) {
				if(/^[-*]\s+\[(?<enable>[ Xx])\]\s+(?<option>[\w-]+)(?::\s+(?<value>.*?))?\s*$/ && $+{enable} ne ' ') {
					my ($option, $value) = @+{qw/option value/};
	
					warn "$self->{livemanrc}:$.: not exists $option\n" unless exists $self->{option}{$option};

					if($option eq 'harness' and !($value ~~ [qw/yath prove/])) {
						warn "harness maybe prove or yath, not `$value`! Set as yath\n";
						$value = 'yath';
					}
					
					$self->{option}{$option} = $value // 1;
				}
			}
		}
		close $f;
	};

	$self
}

# Строка опции в livemanrc.md (без завершающих переводов строк)
sub _md_option {
	my ($self, $name) = @_;
	my $value = $self->{option}{$name};
	my $remark = $self->{remark}{$name} // $name;
	my $suffix = $value? ": $value": '';
	"$remark.\n\n* [ ] $name$suffix"
}

# Добавляет или обновляет livemanrc.md
sub update {
	my ($self) = @_;

	unless(-e $self->livemanrc) {
		my $option = join "\n\n", map { $self->_md_option($_) } sort keys %{$self->{option}};
		write_text $self->livemanrc, "# OPTIONS\n\n$option\n";
	}
	else {
		local $_ = read_text $self->livemanrc;

		my $has_section = s{(^\#\s+OPTIONS\s*\n)(.*?)(?= ^\#[\ \t]*$|\z)}{
			my ($head, $body) = ($1, $2);
			$body =~ s/^\s+//;
			$body =~ s/\s+\z//;
			for my $name (sort keys %{$self->{option}}) {
				next if $body =~ /^[-*]\s+\[[ Xx]\]\s+\Q$name\E(?::|\s|$)/m;
				$body .= ($body eq ''? '': "\n\n") . $self->_md_option($name);
			}
			"# OPTIONS\n\n$body\n\n"
		}emsx;

		# Если секции # OPTIONS нет – добавляем её в конец файла вместе с опциями
		if(!$has_section) {
			my $option = join "\n\n", map { $self->_md_option($_) } sort keys %{$self->{option}};
			$_ = ($_ =~ s/\s+\z//r) . "\n\n# OPTIONS\n\n$option\n";
		}

		write_text $self->livemanrc, $_;
	}
	
	$self
}

1;

__END__

=encoding utf-8

=head1 NAME

Liveman::RC - creates and reads the configuration file C<livemanrc.md>

=head1 SYNOPSIS

	use Liveman::RC;
	
	Liveman::RC->new->update;

The livemanrc.md file is:

	# OPTIONS
	
	Test harness: `prove` or `yath` (`-p`/`--prove` and `-y`/`--yath`).
	
	* [ ] harhess: yath
	
	Extra command line options for the harness (`-O`/`--options`).
	
	* [ ] harness-options
	
	Adds version to `requires` by outputting `-D`/`--cpanfile` and `-d`/`--diff-cpanfile`.
	
	* [ ] with-version
	
	Generate tests without `String::Diff`/`Data::Dumper`/`Term::ANSIColor` helpers. Assertions use plain `Test::More` (`is`, `like`, `ok`) without diff diagnostics.
	
	* [ ] without-diff

=head1 DESCRIPTION

The module is responsible for C<livemanrc.md> - a file with default options for C<liveman>.

The file contains a section C<#OPTIONS>, in which each option is written as a list item with a checkbox:

=over

=item * C<[X]> - the option is applied;

=item * C<[ ]> - option is not used;

=item * C<[X] option: value> - the option is applied with the value C<value> (for non-boolean options).

=back

Command line options (C<-w>/C<-W>, C<-v>/C<-V>) override values from the file.

=head1 SUBROUTINES

=head2 new (%param)

Constructor. Initializes known options (C<option>) and their descriptions (C<remark>):

	my $rc = Liveman::RC->new;
	
	$rc->{option}{'with-version'}      # -> 0
	$rc->{option}{'without-diff'}      # -> 0
	$rc->{option}{'harhess'}           # => yath
	$rc->{option}{'harness-options'}   # -> ""

You can create with a different path to the file:

	Liveman::RC->new(livemanrc => "sub/custom.md")->livemanrc  # => sub/custom.md

=head2 livemanrc ()

Returns the path to the configuration file (default C<livemanrc.md>):

	Liveman::RC->new->livemanrc  # -> "livemanrc.md"

=head2 load ()

Reads C<livemanrc.md> (if it exists) and fills C<option> with the values from the C<#OPTIONS> section. If the file does not exist, it does not change anything.

	use File::Slurper qw/read_text write_text/;
	
	write_text 'livemanrc.md', << 'END';
	# OPTIONS
	
	* [X] with-version
	
	* [ ] without-diff
	END
	
	my $rc = Liveman::RC->new->load;
	$rc->{option}{'with-version'}   # -> 1
	$rc->{option}{'without-diff'}   # -> 0

Options missing from the file retain their default values. An unknown option causes a warning.

=head2 update ()

Creates C<livemanrc.md> if it does not exist, or adds missing options to the C<# OPTIONS> section, without touching those already described.

Creation from scratch - the file contains all known options:

	unlink 'livemanrc.md';
	Liveman::RC->new->update;
	
	my $rc_content = read_text 'livemanrc.md';
	
	$rc_content =~ /\* \[ \] with-version/  # -> 1
	$rc_content =~ /\* \[ \] without-diff/  # -> 1

Adding the missing option to an existing section:

	write_text 'livemanrc.md', << "END";
	# OPTIONS
	
	My custom description.
	
	* [X] with-version
	END
	
	Liveman::RC->new->load->update;
	
	my $upd = read_text 'livemanrc.md';
	
	$upd =~ /My custom description/ # -> 1
	$upd =~ /\* \[X\] with-version/ # -> 1
	$upd =~ /\* \[ \] without-diff/ # -> 1

The repeated call to C<update> is idempotent:

	my $before = read_text 'livemanrc.md';
	
	Liveman::RC->new->load->update;
	
	my $after = read_text 'livemanrc.md';
	
	$before eq $after  # -> 1

=head1 AUTHOR

Yaroslav O. Kosmina L<mailto:dart@cpan.org>

=head1 LICENSE

⚖ B<GPLv3>

=head1 COPYRIGHT

The Liveman::RC module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.

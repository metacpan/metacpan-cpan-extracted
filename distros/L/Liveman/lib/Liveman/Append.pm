package Liveman::Append;
use common::sense;

use File::Spec qw//;
use File::Slurper qw/read_text write_text/;
use File::Find::Wanted qw/find_wanted/;
use Term::ANSIColor qw/colored/;
use Text::Trim qw/trim/;

# Конструктор
sub new {
	my $cls = shift;
	my $self = bless {@_}, $cls;
	delete $self->{files} if $self->{files} && !scalar @{$self->{files}};
	$self
}

# Пакет из пути
sub _pkg($) {
	my ($pkg) = @_;
	my @pkg = File::Spec->splitdir($pkg);
	shift @pkg; # Удаляем lib/
	$pkg[$#pkg] =~ s!\.\w+$!!; # Удаляем расширение
	join "::", @pkg
}

# Переменная из пакета
sub _var($) {
	'$' . lcfirst( shift =~ /(::|^)(\w+)$/? $2: () )
}

# Добавляет точку в конец комментария
sub _add_dot_in_remark($) {
	$_[0] =~ s/\s*$//;
	$_[0] =~ s/$/./ if $_[0] !~ /[.?!…]$/;
}

# Для метода для вставки
sub _md_method(@) {
	my ($pkg, $sub, $args, $remark) = @_;
	my $sub_args = "$sub ($args)";
	$args = "($args)" if $args;

	_add_dot_in_remark $remark;
	my $var = _var $pkg;
	<< "END";
## $sub_args

$remark

```perl
my $var = $pkg->new;
$var\->$sub$args  # -> .3
```

END
}

# Для фичи для вставки
sub _md_feature(@) {
	my ($pkg, $has, $remark) = @_;

	_add_dot_in_remark $remark;
	my $var = _var $pkg;
	<< "END";
## $has

$remark

END
}

# Добавить разделы функций в *.md из *.pm
sub appends {
	my ($self) = @_;
	my $files = $self->{files} // [ find_wanted(sub { /\.pm$/ && -f }, "lib") ];
	$self->append($_) for @$files;
	$self
}

# Добавить разделы функций в *.md из *.pm
sub append {
	my ($self, $pm) = @_;

	my $md = $pm =~ s!(\.\w+)?$!.md!r;

	die "Not file $pm!" if !-f $pm;
	$self->mkmd($md) if !-f $md;

	local $_ = read_text $pm;
	my %sub; my %has; my %aspect; my %have; my %havelock; my %subtype;
	my %kind = (
		sub      => \%sub,
		has      => \%has,
		aspect   => \%aspect,
		have     => \%have,
		havelock => \%havelock,
		subtype  => \%subtype,
	);
	while(m! (^[\ \t]*\# [\ \t]* (?<remark> .*?) [\ \t]* )? \n (
		sub \s+ (?<sub> (\w+|::)+ ) .* 
			( \s* my \s* \( \s* (\$self,? \s* )? (?<args>.*?) \s* \) \s* = \s* \@_; )?
		| has \s+ (?<has> (\w+|'\w+'|"\w+"|\[ \s* ([^\[\]]*?) \s* \])+ )
		| aspect \s+ (?<aspect> ([\w:]+|'[^']*'|"[^"]*") )
		| have \s+ (?<have> ([\w:]+|'[^']*'|"[^"]*") )
		| havelock \s+ (?<havelock> ([\w:]+|'[^']*'|"[^"]*") )
		| [\ \t]*subtype \s+ (?<subtype> ([\w:]+|'[^']*'|"[^"]*") )
	) !mgxn) {
		my %m = %+;
		for my $k (keys %kind) {
			next if !exists $m{$k};
			(my $name = $m{$k}) =~ s/^(['"])|(['"])$//g;
			$kind{$k}{$name} = {%m, pos => length $`} if "_" ne substr $name, 0, 1;
		}
	}

	return $self if !grep { keys %$_ } values %kind;

	$_ = read_text $md;

	my $pkg = _pkg $md;

	my $added = 0;

	# Заголовки секций мануала в порядке следования: существующие заполняются, недостающие создаются
	my @sections = (
		[FEATURES    => \%has, sub { _md_feature $pkg, $_, $has{$_}{remark} }],
		[SUBROUTINES => \%sub, sub { _md_method $pkg, $_, $sub{$_}{args}, $sub{$_}{remark} }],
		[ASPECTS     => \%aspect, sub { _md_feature $pkg, $_, $aspect{$_}{remark} }],
		[HAVES       => \%have, sub { _md_feature $pkg, $_, $have{$_}{remark} }],
		[HAVELOCKS   => \%havelock, sub { _md_feature $pkg, $_, $havelock{$_}{remark} }],
		[SUBTYPES    => \%subtype, sub { _md_feature $pkg, $_, $subtype{$_}{remark} }],
	);

	my @missing;
	for my $section (@sections) {
		my ($title, $items, $md_item) = @$section;
		next if !keys %$items;
		my $head = $title eq "SUBROUTINES"? qr/\w+/: qr/[^\s]+/;

		# Удаляет из %$items уже описанные элементы и возвращает md: заголовок секции ($x) и новые элементы
		my $fresh = sub {
			my ($x) = @_;
			while($x =~ /^##[ \t]+($head)/gm) {
				delete $items->{$1};
			}
			$added += keys %$items;
			$x . join "", map { $md_item->($_) } sort { $items->{$a}{pos} <=> $items->{$b}{pos} } keys %$items
		};

		s{^\#[\ \t]+ (?:\Q$title\E|SUBROUTINES/METHODS) (^```.*?^```|.)*? (?= ^\#\s) }{
			$fresh->($&)
		}emsx or push @missing, [$title, $fresh];
	}

	# Недостающие секции создаются в порядке @sections одним блоком
	if(@missing) {
		my $new = join "", map { my ($t, $f) = @$_; "# $t\n\n" . $f->("") } @missing;
		my $re = qr{^\#[\ \t]+ (?:FEATURES|ASPECTS|HAVES|HAVELOCKS|SUBTYPES|SUBROUTINES|METHODS|SUBROUTINES/METHODS)[\ \t]*\n(?:```.*?```|.)*?(?= ^\#\s|\z) }msx;
		# Блок ставится после последней известной секции, иначе – после DESCRIPTION, иначе – в конец
		my $last;
		while(m{$re}g) { $last = pos }
		if(defined $last) {
			pos($_) = $last;
			s{\G}{$new}e;
		} elsif(s{^\#[\ \t]+ DESCRIPTION (?:^```.*?^```|.)*? (?= ^\#\s) }{$& . $new}emsx) {}
		elsif(s{\z}{$new}ex) {}
		else { die "Нет секции DESCRIPTION!"; }
	}

	if ($added) {
		write_text $md, $_;
		print "🔖 $pm ", colored("⊂", "BRIGHT_GREEN"), " $md ", "\n",
			"  ", scalar keys %has? (colored("FEATURES ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %has), "\n"): (),
			"  ", scalar keys %aspect? (colored("ASPECTS ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %aspect), "\n"): (),
			"  ", scalar keys %have? (colored("HAVES ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %have), "\n"): (),
			"  ", scalar keys %havelock? (colored("HAVELOCKS ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %havelock), "\n"): (),
			"  ", scalar keys %subtype? (colored("SUBTYPES ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %subtype), "\n"): (),
			"  ", scalar keys %sub? (colored("SUBROUTINES ", "BRIGHT_WHITE"), join(colored(", ", "red"), sort keys %sub), "\n"): (),
		;
	} else {
		print "🔖 $pm\n";
	}

	$self->{count}++;
	$self->{added} = $added;
	$self
}

sub _git_user_name { shift->{_git_user_name} //= trim(`git config user.name`) }
sub _git_user_email { shift->{_git_user_email} //= trim(`git config user.email`) }
sub _year { shift->{_year} //= trim(`date +%Y`) }
sub _license { shift->{_license} //= -r "minil.toml" && read_text("minil.toml") =~ /^\s*license\s*=\s*"([^"\n]*)"/m ? ($1 eq "perl_5"? "Perl5": uc($1) =~ s/_/v/r): "Perl5" }
sub _land { shift->{_land} //= `curl "https://ipapi.co/\$(curl https://2ip.ru --connect-timeout 3 --max-time 3 -Ss)/json/" --connect-timeout 3 --max-time 3 -Ss` =~ /country_name": "([^"\n]*)"/ ? ($1 eq "Russia" ? "Rusland" : $1) : 'Rusland' }

# Добавить разделы функций в *.md из *.pm
sub mkmd {
	my ($self, $md) = @_;

	my $pkg = _pkg $md;

	my $author = $self->_git_user_name;
	my $email = $self->_git_user_email;
	my $year = $self->_year;
	my $license = $self->_license;
	my $land = $self->_land;

	write_text $md, << "END";
# NAME

$pkg - 

# SYNOPSIS

```perl
use $pkg;

my ${\_var $pkg} = $pkg->new;
```

# DESCRIPTION

.

# FEATURES

# SUBROUTINES

# ASPECTS

# HAVES

# HAVELOCKS

# SUBTYPES

# AUTHOR

$author <$email>

# LICENSE

⚖ **$license**

# COPYRIGHT

The $pkg module is copyright © $year $author. $land. All rights reserved.
END
}

1;

__END__

=encoding utf-8

=head1 NAME

Liveman::Append - adds sections for methods and functions from C<lib/**.pm> to C<lib/**.md>

=head1 SYNOPSIS

	use Liveman::Append;
	
	my $liveman_append = Liveman::Append->new;
	
	ref $liveman_append     # => Liveman::Append

=head1 DESCRIPTION

Adds a guide on the methods and functions of the modules (C<lib/**.pm>) to their guidelines (C<lib/**.md>).

=over

=item 1. Methods is a Perl subroutine starting with the C<sub> keyword.

=item 2. Features are instance properties added by OOP frameworks such as C<Aion>, C<Mouse>, C<Moose>, C<Moo>, C<Mo>, and starting with the C<has> keyword.

=item 3. Aspects, haves and havelocks (C<Aion>) - are declared with the words C<aspect>, C<have> and C<havelock> from the beginning of the line; fall into the C<ASPECTS>, C<HAVES> and C<HAVELOCKS> sections respectively.

=item 4. C<subtype> (C<Aion::Types>) - declared with the word C<subtype> with any indentation at the beginning of the line and falls into the C<SUBTYPES> section.

=back

A new manual is created with sections in the order C<FEATURES>, C<SUBROUTINES>, C<ASPECTS>, C<HAVES>, C<HAVELOCKS>, C<SUBTYPES>. If there is already a manual, the order of its sections is preserved - the author is free to arrange them at his own discretion; the missing sections are only added.

=head1 SUBROUTINES

=head2 new (@params)

Constructor.

=head2 mkmd ($md)

Creates an md-file.

=head2 appends ()

Adds to C<lib/**.md> from C<lib/**.pm> subprograms and features.

=head2 append ($path)

Adds subprograms and functions from the module (C<$path>) to its manual.

File lib/Alt/The/Plan.pm:

	package Alt::The::Plan;
	
	# The table
	have table => (name => 'alt_the_plan');
	
	# Append has
	has realloc => (is => 'ro');
	
	sub planner {
		my ($self) = @_;
	}
	
	# This is first!
	sub miting {
		my ($self, $meet, $man, $woman) = @_;
	}
	
	sub _exquise_me {
		my ($self, $meet, $man, $woman) = @_;
	}
	
	BEGIN {
		# The subtype Load
		subtype 'Load[the...]', where { ... };
	}
	
	# The aspect: has x => (alloc => 1);
	aspect alloc => sub { ... };
	
	# The havelock: have table => (name => '...');
	havelock table => sub { ... };
	
	1;



	-e "lib/Alt/The/Plan.md" # -> undef
	
	# Set the mocks:
	*Liveman::Append::_git_user_name = sub {'Yaroslav O. Kosmina'};
	*Liveman::Append::_git_user_email = sub {'dart@cpan.org'};
	*Liveman::Append::_year = sub {2023};
	*Liveman::Append::_license = sub {"Perl5"};
	*Liveman::Append::_land = sub {"Rusland"};
	
	my $liveman_append = Liveman::Append->new->append("lib/Alt/The/Plan.pm");
	$liveman_append->{count}	# -> 1
	$liveman_append->{added}	# -> 7
	
	-e "lib/Alt/The/Plan.md" # -> 1
	
	# And again:
	$liveman_append = Liveman::Append->new->append("lib/Alt/The/Plan.pm");
	$liveman_append->{count}	# -> 1
	$liveman_append->{added}	# -> 0

File lib/Alt/The/Plan.md is:

	# NAME
	
	Alt::The::Plan - 
	
	# SYNOPSIS
	
	\```perl
	use Alt::The::Plan;
	
	my $plan = Alt::The::Plan->new;
	\```
	
	# DESCRIPTION
	
	.
	
	# FEATURES
	
	## realloc
	
	Append has.
	
	# SUBROUTINES
	
	## planner ()
	
	.
	
	\```perl
	my $plan = Alt::The::Plan->new;
	$plan->planner  # -> .3
	\```
	
	## miting ($meet, $man, $woman)
	
	This is first!
	
	\```perl
	my $plan = Alt::The::Plan->new;
	$plan->miting($meet, $man, $woman)  # -> .3
	\```
	
	# ASPECTS
	
	## alloc
	
	The aspect: has x => (alloc => 1);.
	
	# HAVES
	
	## table
	
	The table.
	
	# HAVELOCKS
	
	## table
	
	The havelock: have table => (name => '...');.
	
	# SUBTYPES
	
	## Load[the...]
	
	The subtype Load.
	
	# AUTHOR
	
	Yaroslav O. Kosmina <dart@cpan.org>
	
	# LICENSE
	
	⚖ **Perl5**
	
	# COPYRIGHT
	
	The Alt::The::Plan module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.

C<aspect>, C<have> and C<havelock> are only counted if they appear at the beginning of the line (without leading spaces); names may be in quotation marks. C<subtype> is taken into account with any indentation at the beginning of the line and goes into the C<SUBTYPES> section.

File lib/Alt/The/Aspect.pm:

	package Alt::The::Aspect;
	
	aspect 'alloc' => sub { ... };
	
	have table => (name => 'aspect');
	
	havelock "table" => sub { ... };
	
	BEGIN {
		subtype 'Load[the...]', where { ... };
	}
	
	# Not at the start of a line:
	my $x = aspect skipped => sub { ... };
		have indented => (name => 'no');
	
	1;



	*Liveman::Append::_git_user_name = sub {'Yaroslav O. Kosmina'};
	*Liveman::Append::_git_user_email = sub {'dart@cpan.org'};
	*Liveman::Append::_year = sub {2023};
	*Liveman::Append::_license = sub {"Perl5"};
	*Liveman::Append::_land = sub {"Rusland"};
	
	my $liveman_append = Liveman::Append->new->append("lib/Alt/The/Aspect.pm");
	$liveman_append->{added}	# -> 4

File lib/Alt/The/Aspect.md is:

	# NAME
	
	Alt::The::Aspect - 
	
	# SYNOPSIS
	
	\```perl
	use Alt::The::Aspect;
	
	my $aspect = Alt::The::Aspect->new;
	\```
	
	# DESCRIPTION
	
	.
	
	# FEATURES
	
	# SUBROUTINES
	
	# ASPECTS
	
	## alloc
	
	.
	
	# HAVES
	
	## table
	
	.
	
	# HAVELOCKS
	
	## table
	
	.
	
	# SUBTYPES
	
	## Load[the...]
	
	.
	
	# AUTHOR
	
	Yaroslav O. Kosmina <dart@cpan.org>
	
	# LICENSE
	
	⚖ **Perl5**
	
	# COPYRIGHT
	
	The Alt::The::Aspect module is copyright © 2023 Yaroslav O. Kosmina. Rusland. All rights reserved.

=head1 AUTHOR

Yaroslav O. Kosmina L<mailto:dart@cpan.org>

=head1 LICENSE

⚖ B<GPLv3>

=head1 COPYRIGHT

The Liveman::Append module is Copyright © 2023 Yaroslav O. Kosmina. Rusland. All Rights Reserved.

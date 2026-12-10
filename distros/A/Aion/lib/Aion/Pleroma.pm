package Aion::Pleroma;
# Контейнер для эонов (сервисов)
use common::sense;
use warnings FATAL => 'recursion';

our $VERSION = "2.7";

use Aion;

use Guard qw/guard/;

BEGIN {
	subtype 'EonIni', as Dict[
		class => Option[PackageName],
		method => Option[Str],
		arguments => Option[HashRef | ArrayRef],
		calls => Option[ArrayRef[ArrayRef() & Lim[1, '+inf']]],
	];
}

use Aion::Env AION_ANNOTATION_INI => (isa => Str, default => 'etc/annotation');
use Aion::Env AION_PLEROMA_AUTOWARE => (isa => Bool, default => 1);
use Aion::Env::Etc EON => (isa => HashRef[EonIni], default => {}, key => 'aion.eon');

# Путь к файлу аннотаций
has annotation_ini => (is => 'ro', isa => Maybe[Str], default => AION_ANNOTATION_INI . "/eon.ann");

# Конфигурация: ключ => хеш-описание эона {class, arguments, calls}
has pleroma => (is => 'ro?!', isa => HashRef, default => sub {
	my ($self) = @_;

	$self->{pleroma} = my $pleroma = +{ %{EON()}, 'Aion::Pleroma' => {} };

	my $path = $self->annotation_ini;

	return $pleroma unless defined $path and -f $path;
	
	open my $f, "<:encoding(utf8)", $path or die "Not open $path: $!";
	my $close_f = guard { close $f };
	
	while(<$f>) {
		warn "$path:$.: `$_` corrupt!\n" unless /^(?<action>[\w:]+#\w*),\d+=(?<ann>.*)$/a;
		$self->autoware($+{action}, $+{ann} eq ''? (): $+{ann});
	}
	
	$pleroma
});

# Совокупность порождённых эонов-сервисов
has eon => (is => 'ro', isa => HashRef[Object], lazy => 0, default => sub { +{'Aion::Pleroma' => shift} });

# Загружающиеся эоны
has autoware_on => (is => 'ro', isa => Bool, default => AION_PLEROMA_AUTOWARE);

# Получить эон из контейнера
sub get {
	my ($self, $key) = @_;
	
	my $eon = $self->{eon}{$key};
	return $eon if $eon;

	my $ini = $self->pleroma->{$key};
	unless($ini) {
		if($self->{autoware_on} and $key =~ /^([\w:]+)(#\w+)?$/ and _find_pm($1)) {
			$self->autoware($key);
			$ini = $self->{pleroma}{$key};
		}

		return undef unless $ini;
	}
	
	my ($class, $method, $arguments, $calls) = @$ini{qw/class method arguments calls/};
	$class //= $key;
	unless($class->can('new') || $class->can('does')) {
		my $class_path = _need_pkg($class);
		require $class_path if $class_path;
	}

	my $method = $ini->{method} // 'new';
	$eon = $class->$method($self->_arguments($arguments));

	for my $call (@$calls) {
    	my ($method, @args) = @$call;
    	$eon->$method($self->_arguments(\@args));
	}

	$self->{eon}{$key} = $eon;
}

# Получить эон из контейнера или исключение, если его там нет
sub resolve {
	my ($self, $key) = @_;

	$self->get($key) // die "$key is'nt eon!";
}

# Добавить в плерому эон. $action — строка <класс> или <класс#метод> либо хеш (class?, method?, arguments?, calls?)
sub autoware {
	my ($self, $action, $key) = @_;
	
	if(ref $action) {
		$key //= $action->{class};
	} else {
		$key //= $action =~ s/#$//r;
		die "autoware: $action is'nt pkg or pkg#method!" if $action !~ /^([a-z_]\w*(?:::[a-z_]\w*)*)(?:#(?:([a-z_]\w*))?)?\z/ai;
		$action = +{ class => $1, method => $2 };
	}

	die "autoware key `$key` is empty" if $key !~ /\S/;

	delete $action->{class} if $key eq $action->{class};
	delete $action->{method} if $action->{method} =~ /^(|new)\z/;

	PackageName->validate($key, "autoware `$key`") unless exists $action->{class};
	EonIni->{as}->validate($action, "autoware `$key`");

	my $pleroma = $self->pleroma;
	die "autoware: $key exists!" if exists $pleroma->{$key};
	$pleroma->{$key} = $action;

	$self
}

# Плоский список разрезолвленных аргументов
sub _arguments {
	my ($self, $args) = @_;

	!defined($args)? ():
	ref $args eq 'HASH'? %{$self->_resolve_args($args)}: @{$self->_resolve_args($args)};
}

# Заменить в аргументах ссылки "@key" на эоны
sub _resolve_args {
	my ($self, $args) = @_;
	if(ref $args eq 'ARRAY') { +[ map { $self->_resolve_value($_) } @$args ] }
	else { +{ map { $_ => $self->_resolve_value($args->{$_}) } keys %$args } }
}

# Значение, начинающееся с "@", воспринимается как ссылка на эон
sub _resolve_value {
	my ($self, $val) = @_;
	defined $val && !ref $val && $val =~ /^@(.+)/? $self->resolve($1): $val;
}

# Требуется ли загрузить пакет? Тогда выдаёт $path, а иначе – undef
sub _need_pkg {
	my ($pkg) = @_;
	return undef if $pkg->can('new') || $pkg->can('does');
	$pkg =~ s!::!/!g;
	$pkg =~ s!\z!.pm!;
	return undef if $INC{$pkg};	
	$pkg
}

# Есть ли файл такого пакета на @INC (для ветки autoware в get)
sub _find_pm {
	my ($pkg) = @_;
	my $path = _need_pkg($pkg) // return '';
	for my $dir (@INC) {
		return 1 if !ref $dir and -e "$dir/$path";
	}
	''
}

1;

__END__

=encoding utf-8

=head1 NAME

Aion::Pleroma - container of aeons

=head1 SYNOPSIS

	use Aion::Pleroma;
	
	my $pleroma = Aion::Pleroma->new;
	
	$pleroma->get('user') # -> undef
	$pleroma->resolve('user') # @-> user is'nt eon!

=head1 DESCRIPTION

Implements the dependency container pattern.

An eon is created when requesting from a container via the C<get> or C<resolve> method, or via the C<eon> aspect as a lazy C<default>. Laziness can be canceled via the C<lazy> aspect.

The container can be obtained using C<< Aion-E<gt>pleroma >>.

The configuration for creating eons is obtained from the C<PLEROMA> config and the annotation file (see C<Aion::Annotation>).
=head1 CONFIG

Module settings that can be set in C<.env>:

=over

=item * AION_PLEROMA_AUTOWARE – load modules automatically, even if they are not specified in the configuration. Default is C<1>.

=back

=head1 EONS FROM CONFIG

You can add the C<aion.eon> key to C<etc/*.yml> with a description of additional eons. This allows you to assemble eons declaratively: specify constructor arguments (named or ordered), call methods after creation, and pass references to other eons via C<@>.

Let us describe the classes of eons.

File lib/Ex/Eon/Astronomer.pm:

	package Ex::Eon::Astronomer;
	use strict; use warnings;
	
	sub new { my ($class, $name, $telescope) = @_; bless { name => $name, telescope => $telescope, seen => [] }, $class }
	sub name      { $_[0]{name} }
	sub telescope { $_[0]{telescope} }
	sub seen      { $_[0]{seen} }
	sub observe   {
		my ($self, $body) = @_;
		die "body is'nt Planet!" unless $body && $body->isa('Ex::Eon::Planet');
		push @{ $self->{seen} }, $body;
		$body
	}
	
	1;

File lib/Ex/Eon/Planet.pm:

	package Ex::Eon::Planet;
	use common::sense;
	use Aion;
	
	has name       => (is => 'ro');
	has moons      => (is => 'ro', default => 0);
	has discoverer => (is => 'ro');
	
	1;

Now the configuration of the eons. The eon-scientist C<Ex::Eon::Galileo> has arguments specified in order (C<arguments> is an array), after creation the C<observe> method is called with a link to another eon (C<@Ex::Eon::Saturn>). For planets, C<arguments> is a hash, and the C<discoverer> argument refers (C<@>) to the scientist's eon.

File etc/aion/include.yml:

	aion:
	  eon:
	    Ex::Eon::Jupiter:
	      class: 'Ex::Eon::Planet'
	      arguments:
	        name: 'Jupiter'
	        moons: 95
	        discoverer: '@Ex::Eon::Galileo'
	    Ex::Eon::Saturn:
	      class: 'Ex::Eon::Planet'
	      arguments:
	        name: 'Saturn'
	        moons: 146
	    Ex::Eon::Galileo:
	      class: 'Ex::Eon::Astronomer'
	      arguments: [ 'Galileo Galilei', 'refracting telescope' ]
	      calls:
	        - [observe, '@Ex::Eon::Saturn']

In the configuration, the eon C<Ex::Eon::Jupiter> is described before C<Ex::Eon::Galileo> (which it refers to via C<@>). The order of description is not important: eons are generated lazily when requested, so the C<@> link is resolved to a ready-made eon.

Let's read the configuration from C<etc/aion/include.yml> and pass it to the container.

	use Aion::Pleroma;
	use Aion::Env::Etc ();
	
	my $etc = Aion::Env::Etc::parse('etc/aion/include.yml');
	my $pleroma = Aion::Pleroma->new(pleroma => $etc->{aion}{eon});
	
	my $jupiter = $pleroma->resolve('Ex::Eon::Jupiter');
	$jupiter->name             # => Jupiter
	$jupiter->moons            # => 95
	$jupiter->discoverer->name # => Galileo Galilei
	ref($jupiter->discoverer)  # => Ex::Eon::Astronomer
	
	my $galileo = $pleroma->resolve('Ex::Eon::Galileo');
	$galileo->name            # => Galileo Galilei
	$galileo->telescope       # => refracting telescope
	ref($galileo->seen->[0])  # => Ex::Eon::Planet
	$galileo->seen->[0]->name # => Saturn

=head2 Circular dependency

If eons refer to each other, then the container will not be able to spawn them.

	my $cnt = Aion::Pleroma->new;
	
	$cnt->autoware(+{
		class => 'Ex::Eon::Astronomer',
		arguments => [ 'Galileo Galilei', 'refracting telescope' ],
		calls => [[ 'observe', '@Ex::Eon::Planet' ]],
	}, 'Ex::Eon::Galileo');
	
	$cnt->autoware(+{
		class => 'Ex::Eon::Planet',
		arguments => { name => 'Planet', moons => 95, discoverer => '@Ex::Eon::Galileo' },
	}, 'Ex::Eon::Planet');
	
	$cnt->get('Ex::Eon::Planet') # @-> Deep recursion on subroutine "Aion::Pleroma::get"

=head2 Eon description keys

Each eon in C<aion.eon> is described by a string or hash.

The line specifies the constructor C<'class#method'> (or just C<'class'>), the default method is C<new>. This is how the simplest eons are created without arguments.

The hash can contain the keys:

=over

=item * C<class> – class (package) of the eon. If not specified and the eon key is similar to the class name (C</^[\w:]+$/>), the key itself is used.

=item * C<method> – method of the constructor class. Defaults to C<new>.

=item * C<arguments> – constructor arguments:

=item * hash – named arguments (C<< new =E<gt> %hash >>);

=item * array – ordered arguments (C<< new =E<gt> @array >>).

=item * C<calls> – list of method calls after eon creation. Each call is a method name (without arguments) or an array C<[method_name, arguments...]>.

=back

An argument (or call element) value starting with C<@> is treated as a reference to another eon: C<@key> is replaced by the child eon from the container.

=head1 FEATURES

=head2 pleroma

Configuration: key => 'class#class_method'.

File lib/Ex/Eon/AnimalEon.pm:

	package Ex::Eon::AnimalEon;
	#@eon
	
	use common::sense;
	
	use Aion;
	 
	has role => (is => 'ro');
	
	#@eon ex.cat
	sub cat { __PACKAGE__->new(role => 'cat') }
	
	#@eon
	sub dog { __PACKAGE__->new(role => 'dog') }
	
	1;

File etc/annotation/eon.ann:

	Ex::Eon::AnimalEon#,2=
	Ex::Eon::AnimalEon#cat,10=ex.cat
	Ex::Eon::AnimalEon#dog,13=Ex::Eon::AnimalEon#dog



	Aion::Pleroma->new->pleroma # --> { "Ex::Eon::AnimalEon#dog" => { class => "Ex::Eon::AnimalEon", method => "dog" }, "Ex::Eon::AnimalEon" => {}, "ex.cat" => { class => "Ex::Eon::AnimalEon", method => "cat" }, "Aion::Pleroma" => {} }

=head2 eon

The totality of generated eons.

	my $pleroma = Aion::Pleroma->new;
	
	$pleroma->eon # --> { "Aion::Pleroma" => $pleroma }
	my $cat = $pleroma->resolve('ex.cat');
	$pleroma->eon # --> { "ex.cat" => $cat, "Aion::Pleroma" => $pleroma }

=head1 SUBROUTINES

=head2 get ($key)

Receive an eon from the container.

	my $pleroma = Aion::Pleroma->new;
	$pleroma->get('') # -> undef
	$pleroma->get('Ex::Eon::AnimalEon#dog')->role # => dog

=head2 resolve ($key)

Get an eon from the container or an exception if it is not there.

	my $pleroma = Aion::Pleroma->new;
	$pleroma->resolve('e.ibex') # @=> e.ibex is'nt eon!
	$pleroma->resolve('Ex::Eon::AnimalEon#dog')->role # => dog

=head2 autoware ($config, [$key])

Add an aeon to the pleroma. C<$config> – the string C<'class#method'> (or just C<'class'>) or a hash with the keys C<class>, C<method>, and optionally C<arguments>/C<calls> (see above). If C<$key> is not specified, it is output from the configuration.

File lib/Ex/Eon/AstroEon.pm:

	package Ex::Eon::AstroEon;
	use common::sense;
	use Aion;
	
	has role => (is => 'ro', default => 'upiter');
	sub mars { __PACKAGE__->new(role => 'mars') }
	sub venus { __PACKAGE__->new(role => 'venus') }
	
	1;



	my $pleroma = Aion::Pleroma->new;
	$pleroma->autoware('Ex::Eon::AstroEon')->get('Ex::Eon::AstroEon')->role # => upiter
	$pleroma->autoware('Ex::Eon::AstroEon#mars', 'ex.mars')->get('ex.mars')->role # => mars
	$pleroma->autoware('Ex::Eon::AstroEon#venus')->get('Ex::Eon::AstroEon#venus')->role # => venus
	
	$pleroma->autoware({class => 'Ex::Eon::AstroEon', method => 'venus'}) # @-> autoware: Ex::Eon::AstroEon exists!
	$pleroma->autoware({class => 'Ex::Eon::AstroEon', method => 'venus'}, 'ex.venus')->get('ex.venus')->role # => venus
	
	$pleroma->autoware('Ex::Eon::AstroEon') # @-> autoware: Ex::Eon::AstroEon exists!
	$pleroma->autoware('Ex::Eon::AstroEon#mars', 'Ex::Eon::AstroEon#venus') # @-> autoware: Ex::Eon::AstroEon#venus exists!

=head1 AUTHOR

Yaroslav O. Kosmina L<mailto:dart@cpan.org>

=head1 LICENSE

⚖ B<GPLv3>

=head1 COPYRIGHT

The Aion::Pleroma module is copyright © 2025 Yaroslav O. Kosmina. Rusland. All rights reserved.

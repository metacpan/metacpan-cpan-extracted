package Business::BR::NFSe::DANFSe;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use Encode ();
use List::Util qw(max min);
use IBGE::Municipios;

our $VERSION = '0.02';

###########################################################################
## Layout do DANFSe v2.0 (Anexo I da NT SE/CGNFS-e nº 008, v1.02).
##
## Medidas em centímetros, como na tabela do item 2.4.5. O PDF usa pontos
## (1 cm = 72/2.54 pt) e origem no canto inferior esquerdo; _y() converte o
## "topo" em centímetros, usado no modelo, para a coordenada PDF.
###########################################################################
use constant CM     => 72 / 2.54;
use constant PAGE_W => 21;
use constant PAGE_H => 29.7;

my $LEFT       = 0.3;
my $WIDTH      = 20.4;
my @COL        = (0.3, 5.41, 10.51, 15.62);
my $COL_WIDTH  = 5.09;
my $WIDE       = 10.19;
my $LINE_HEIGHT = 0.3;

my $BLACK     = '#000000';
my $SHADE     = '#F2F2F2';   # cinza 5% (item 2.2.3)
my $WATERMARK = '#A6A6A6';   # cinza K35 (item 2.5)
my $RED       = '#FF0000';

my %CODES = (
    tpEmit => {
        '1' => 'Prestador',
        '2' => 'Tomador',
        '3' => 'Intermediário',
    },
    cStat => {
        '100' => 'NFS-e Gerada',
        '101' => 'NFS-e de Substituição Gerada',
        '102' => 'NFS-e de Decisão Judicial',
        '103' => 'NFS-e Avulsa',
        '107' => 'NFS-e MEI',
    },
    finNFSe => { '0' => 'NFS-e regular' },
    opSimpNac => {
        '1' => 'Não Optante',
        '2' => 'Optante - Microempreendedor Individual (MEI)',
        '3' => 'Optante - Microempresa ou Empresa de Pequeno Porte (ME/EPP)',
    },
    regApTribSN => {
        '1' => 'Regime de apuração dos tributos federais e municipal pelo Simples Nacional',
        '2' => 'Regime de apuração dos tributos federais pelo Simples Nacional e ISSQN por fora do Simples Nacional conforme respectiva legislação municipal do tributo',
        '3' => 'Regime de apuração dos tributos federais e municipal por fora do Simples Nacional conforme respectivas legislações federal e municipal de cada tributo',
    },
    tribISSQN => {
        '1' => 'Operação Tributável',
        '2' => 'Imunidade',
        '3' => 'Exportação de serviço',
        '4' => 'Não Incidência',
    },
    regEspTrib => {
        '0' => 'Nenhum',
        '1' => 'Ato Cooperado (Cooperativa)',
        '2' => 'Estimativa',
        '3' => 'Microempresa Municipal',
        '4' => 'Notário ou Registrador',
        '5' => 'Profissional Autônomo',
        '6' => 'Sociedade de Profissionais',
        '9' => 'Outros',
    },
    tpImunidade => {
        '0' => 'Imunidade (tipo não informado na nota de origem)',
        '1' => 'Patrimônio, renda ou serviços, uns dos outros (CF88, Art 150, VI, a)',
        '2' => 'Templos de qualquer culto (CF88, Art 150, VI, b)',
        '3' => 'Patrimônio, renda ou serviços dos partidos políticos, inclusive suas fundações, das entidades sindicais dos trabalhadores, das instituições de educação e de assistência social, sem fins lucrativos, atendidos os requisitos da lei (CF88, Art 150, VI, c)',
        '4' => 'Livros, jornais, periódicos e o papel destinado a sua impressão (CF88, Art 150, VI, d)',
        '5' => 'Fonogramas e videofonogramas musicais produzidos no Brasil contendo obras musicais ou literomusicais de autores brasileiros e/ou obras em geral interpretadas por artistas brasileiros bem como os suportes materiais ou arquivos digitais que os contenham, salvo na etapa de replicação industrial de mídias ópticas de leitura a laser (CF88, Art 150, VI, e)',
    },
    tpSusp => {
        '1' => 'Exigibilidade Suspensa por Decisão Judicial',
        '2' => 'Exigibilidade Suspensa por Processo Administrativo',
    },
    tpBM => {
        '1' => 'Isenção',
        '2' => 'Redução da BC em percentual',
        '3' => 'Redução da BC em valor',
        '4' => 'Alíquota Diferenciada',
    },
    tpRetISSQN => {
        '1' => 'Não Retido',
        '2' => 'Retido pelo Tomador',
        '3' => 'Retido pelo Intermediário',
    },
    tpRetPisCofins => {
        '0' => 'PIS/COFINS/CSLL Não Retidos',
        '1' => 'PIS/COFINS Retidos',
        '2' => 'PIS/COFINS Não Retidos',
        '3' => 'PIS/COFINS/CSLL Retidos',
        '4' => 'PIS/COFINS Retidos, CSLL Não Retido',
        '5' => 'PIS Retido, COFINS/CSLL Não Retido',
        '6' => 'COFINS Retido, PIS/CSLL Não Retido',
        '7' => 'PIS Não Retido, COFINS/CSLL Retidos',
        '8' => 'PIS/COFINS Não Retidos, CSLL Retido',
        '9' => 'COFINS Não Retido, PIS/CSLL Retidos',
    },
);

my %UF = (
    11 => 'RO', 12 => 'AC', 13 => 'AM', 14 => 'RR', 15 => 'PA', 16 => 'AP', 17 => 'TO',
    21 => 'MA', 22 => 'PI', 23 => 'CE', 24 => 'RN', 25 => 'PB', 26 => 'PE', 27 => 'AL',
    28 => 'SE', 29 => 'BA', 31 => 'MG', 32 => 'ES', 33 => 'RJ', 35 => 'SP', 41 => 'PR',
    42 => 'SC', 43 => 'RS', 50 => 'MS', 51 => 'MT', 52 => 'GO', 53 => 'DF',
);

my %CANCELLING = map { $_ => 1 } qw(101101 105104 305101);
my $REPLACING = '105102';

sub render {
    my ($class, $xml, %opts) = @_;
    croak 'DANFSe: XML da NFS-e não informado'
        unless defined $xml && length $xml;

    my $status = $opts{status} // status_from_events($opts{events} || []);
    my $data = build_data($xml, $status);
    return draw($data, %opts);
}

sub status_from_events {
    my ($events) = @_;
    my $cancelled = 0;
    for my $event_xml (@$events) {
        next unless defined $event_xml;
        my ($code) = $event_xml =~ /<(?:\w+:)?e(\d{6})>/;
        next unless defined $code;
        return 'replaced' if $code eq $REPLACING;
        $cancelled = 1 if $CANCELLING{$code};
    }
    return $cancelled ? 'cancelled' : undef;
}


# Leitura do XML da NFS-e e montagem do conteúdo do DANFSe.
sub build_data {
    my ($xml, $status) = @_;

    eval { require XML::LibXML; 1 }
        or croak 'DANFSe: o módulo XML::LibXML é necessário para ler o XML da NFS-e (cpanm XML::LibXML): ' . $@;
    my $doc  = _parse_xml($xml);
    my $root = $doc->documentElement;
    my $inf  = _node($root, 'infNFSe')
        or croak 'DANFSe: XML não é de uma NFS-e nacional (falta NFSe/infNFSe)';
    my $id = _at($inf, '@Id')
        or croak 'DANFSe: XML sem NFSe/infNFSe/@Id';
    (my $access_key = $id) =~ s/\ANFS//;

    my $dps      = _node($inf, 'DPS');
    my $inf_dps  = _node($dps, 'infDPS') || $dps;
    my $emit     = _node($inf, 'emit');
    my $prest    = _node($inf_dps, 'prest');
    my $reg_trib = _node($prest, 'regTrib');
    my $serv     = _node($inf_dps, 'serv');
    my $c_serv   = _node($serv, 'cServ');
    my $dps_vals = _node($inf_dps, 'valores');
    my $trib     = _node($dps_vals, 'trib');
    my $trib_mun = _node($trib, 'tribMun');
    my $trib_fed = _node($trib, 'tribFed');
    my $pis_cof  = _node($trib_fed, 'piscofins');
    my $nfse_vals = _node($inf, 'valores');
    my $dps_ibs  = _node($inf_dps, 'IBSCBS');
    my $ibs      = _node($inf, 'IBSCBS');
    my $ibs_vals = _node($ibs, 'valores');
    my $ibs_tot  = _node($ibs, 'totCIBS');

    my $tp_emit = _at($inf_dps, 'tpEmit');
    my $provider;
    if ($tp_emit && $tp_emit eq '1') {
        my $prest_party = _party($prest);
        $provider = _merge_party(_party_emit($emit), $prest_party);
        # O DANFSe oficial só imprime telefone/e-mail que estejam na DPS.
        $provider->{phone} = $prest_party->{phone};
        $provider->{email} = $prest_party->{email};
    }
    else {
        $provider = _party($prest);
    }
    $provider->{simples_nacional} = _describe($CODES{opSimpNac}, _at($reg_trib, 'opSimpNac'), 40);
    $provider->{simples_regime}   = _describe($CODES{regApTribSN}, _at($reg_trib, 'regApTribSN'), 80);

    my $taker_node = _node($inf_dps, 'toma');
    my $taker = $taker_node && $taker_node->hasChildNodes ? _party($taker_node) : undef;

    my $recipient_node = _node($dps_ibs, 'dest');
    my $recipient;
    if ($recipient_node && $recipient_node->hasChildNodes) {
        $recipient = _party($recipient_node);
        delete $recipient->{municipal_registration};
    }
    elsif ((_at($dps_ibs, 'indDest') // '') eq '0' && $taker) {
        $recipient = 'taker';
    }

    my $intermediary_node = _node($inf_dps, 'interm');
    my $intermediary = $intermediary_node && $intermediary_node->hasChildNodes
        ? _party($intermediary_node)
        : undef;

    my $c_trib_nac = _at($c_serv, 'cTribNac');
    my $emitter_state = _at($emit, 'enderNac/UF');

    my $tax_code = defined $c_trib_nac ? $c_trib_nac : '-';
    $tax_code =~ s/\A(\d{2})(\d{2})(\d{2})\z/$1.$2.$3/;
    $tax_code .= ' / ' . (_at($c_serv, 'cTribMun') // '-');

    my $nbs = _at($c_serv, 'cNBS');
    $nbs = '-' unless defined $nbs;
    $nbs =~ s/\A(\d)(\d{4})(\d{2})(\d{2})\z/$1.$2.$3.$4/;

    my $competence = _at($inf_dps, 'dCompet');
    my $issued_taxation = _at($trib_mun, 'tribISSQN');
    my $no_iss = !defined $issued_taxation || $issued_taxation eq '4';

    my $municipal_tax;
    if (!$no_iss) {
        my $deductions = _node($dps_vals, 'vDedRed');
        my $bm         = _node($trib_mun, 'BM');
        my %tax = (
            taxation              => _describe($CODES{tribISSQN}, $issued_taxation, 21),
            incidence             => _location(_at($inf, 'xLocIncid'), _at($inf, 'cLocIncid'), _at($trib_mun, 'cPaisResult')),
            special_regime        => _describe($CODES{regEspTrib}, _at($reg_trib, 'regEspTrib'), 27),
            immunity              => _describe($CODES{tpImunidade}, _at($trib_mun, 'tpImunidade'), 40),
            suspension            => _describe($CODES{tpSusp}, _at($trib_mun, 'exigSusp/tpSusp'), 40),
            suspension_process    => _at($trib_mun, 'exigSusp/nProcesso') // '-',
            benefit               => _describe($CODES{tpBM}, _at($bm, 'tpBM') // _at($nfse_vals, 'tpBM'), 40),
            benefit_amount        => _money(_at($nfse_vals, 'vCalcBM') // _at($bm, 'vRedBCBM')),
            deductions            => _money(_at($nfse_vals, 'vDR') // _sum(_at($deductions, 'vDR'), _at($ibs_vals, 'vCalcReeRepRes'))),
            unconditional_discount => _money(_at($dps_vals, 'vDescCondIncond/vDescIncond')),
            base                  => _money(_at($nfse_vals, 'vBC')),
            rate                  => _percent(_at($nfse_vals, 'pAliqAplic')),
            withholding           => _describe($CODES{tpRetISSQN}, _at($trib_mun, 'tpRetISSQN'), 25),
            amount                => _money(_at($nfse_vals, 'vISSQN')),
        );
        my $special = $tax{special_regime};
        $tax{show_regime_row} = _any_filled(
            ($special eq $CODES{regEspTrib}{'0'} ? '-' : $special),
            $tax{immunity},
            $tax{suspension},
            $tax{suspension_process},
        ) ? 1 : 0;
        $tax{show_benefit_row} = _any_filled(
            $tax{benefit},
            $tax{benefit_amount},
            $tax{deductions},
            $tax{unconditional_discount},
        ) ? 1 : 0;
        $municipal_tax = \%tax;
    }

    my $retained_pis_cofins = (_at($pis_cof, 'tpRetPisCofins') // '') eq '1';
    my $pc_code = _at($pis_cof, 'tpRetPisCofins');
    my $federal_tax = {
        income_tax          => _money(_at($trib_fed, 'vRetIRRF')),
        social_security     => _money(_at($trib_fed, 'vRetCP')),
        social_contributions => _money($retained_pis_cofins
            ? _sum(_at($trib_fed, 'vRetCSLL'), _at($pis_cof, 'vPis'), _at($pis_cof, 'vCofins'))
            : _at($trib_fed, 'vRetCSLL')),
        show_pis_cofins     => (!defined $competence || substr($competence, 0, 4) <= 2026) ? 1 : 0,
        pis                 => _money($retained_pis_cofins ? 0 : _at($pis_cof, 'vPis')),
        cofins              => _money($retained_pis_cofins ? 0 : _at($pis_cof, 'vCofins')),
        social_contributions_description => defined $pc_code
            ? _clip("$pc_code - " . _describe($CODES{tpRetPisCofins}, $pc_code), 40)
            : '-',
    };

    my $dps_ibs_vals = _node($dps_ibs, 'valores');
    my $dps_ibs_trib = _node($dps_ibs_vals, 'trib');
    my $g_ibs_cbs    = _node($dps_ibs_trib, 'gIBSCBS');
    my $ibs_total    = _at($ibs_tot, 'gIBS/vIBSTot');
    my $cbs_total    = _at($ibs_tot, 'gCBS/vCBS');

    my $loc_code = _at($ibs, 'cLocalidadeIncid');
    my $ibs_cbs = {
        cst_classification => (_at($g_ibs_cbs, 'CST') // '-') . ' / ' . (_at($g_ibs_cbs, 'cClassTrib') // '-'),
        operation => _clip(join(' / ', map { defined $_ ? $_ : '-' } (
            _at($dps_ibs, 'cIndOp'),
            $loc_code,
            _at($ibs, 'xLocalidadeIncid'),
            _uf_from_code($loc_code),
        )), 56),
        exclusions => _money(_sum(
            _at($dps_vals, 'vDescCondIncond/vDescIncond'),
            _at($ibs_vals, 'vCalcReeRepRes'),
            _at($nfse_vals, 'vISSQN'),
            _at($pis_cof, 'vPis'),
            _at($pis_cof, 'vCofins'),
        ) // 0),
        base => _money(_at($ibs_vals, 'vBC')),
        rate_reductions => join(' / ', map { _percent($_) } (
            _at($ibs_vals, 'uf/pRedAliqUF'),
            _at($ibs_vals, 'mun/pRedAliqMun'),
            _at($ibs_vals, 'fed/pRedAliqCBS'),
        )),
        ibs_rates => _percent(_at($ibs_vals, 'uf/pIBSUF')) . ' / ' . _percent(_at($ibs_vals, 'mun/pIBSMun')),
        municipal_effective_rate => _percent(_at($ibs_vals, 'mun/pAliqEfetMun')),
        municipal_amount => _money(_at($ibs_tot, 'gIBS/gIBSMunTot/vIBSMun')),
        state_effective_rate => _percent(_at($ibs_vals, 'uf/pAliqEfetUF')),
        state_amount => _money(_at($ibs_tot, 'gIBS/gIBSUFTot/vIBSUF')),
        ibs_total => _money($ibs_total),
        cbs_rate => _percent(_at($ibs_vals, 'fed/pCBS')),
        cbs_effective_rate => _percent(_at($ibs_vals, 'fed/pAliqEfetCBS')),
        cbs_amount => _money($cbs_total),
    };

    my $info_compl = _node($serv, 'infoCompl');
    my @items = $info_compl ? $info_compl->findnodes('./gItemPed') : ();
    my $item_text = join(', ', grep { defined && length } map { _at($_, 'xItemPed') } @items);
    my @extras = (
        ['Inf. Cont.: ',      _at($info_compl, 'xInfComp')],
        ['NFS-e Subst.: ',    _at($inf_dps, 'subst/chSubstda')],
        ['Doc. Ref.: ',       _at($info_compl, 'docRef')],
        ['Cod. Obra: ',       _at($serv, 'obra/cObra')],
        ['Insc. Imob.: ',     _at($serv, 'obra/inscImobFisc') // _at($dps_ibs, 'imovel/inscImobFisc')],
        ['Cod. Evt.: ',       _at($serv, 'atvEvento/idAtvEvt')],
        ['Doc. Tec.: ',       _at($info_compl, 'idDocTec')],
        ['Núm. Ped.: ',       _at($info_compl, 'xPed')],
        ['Item Ped.: ',       length($item_text) ? $item_text : undef],
        ['Inf. A. T. Mun.: ', _at($inf, 'xOutInf')],
    );
    my $information = join(' | ', map { $_->[0] . $_->[1] } grep { defined $_->[1] } @extras);
    my $totals_line = _approximate_taxes(_node($trib, 'totTrib'));
    my $additional = _clip($information, max(0, 1997 - length($totals_line) - 3));
    $additional = length($additional) ? "$additional | $totals_line" : $totals_line;

    my $header_city = (defined $c_trib_nac && $c_trib_nac =~ /\A99/)
        ? ''
        : _clip((_at($inf, 'xLocEmi') // '-') . ($emitter_state ? " - $emitter_state" : ''), 37);

    my $number = _at($inf, 'nNFSe') // '-';

    return {
        header => {
            city        => $header_city,
            generator   => _at($inf, 'ambGer') // '-',
            environment => _at($inf_dps, 'tpAmb') // '-',
            testing     => ((_at($inf_dps, 'tpAmb') // '') eq '2') ? 1 : 0,
        },
        access_key => $access_key,
        qr_code_url => "https://www.nfse.gov.br/ConsultaPublica?tpc=1&chave=$access_key",
        identification => {
            number      => $number,
            competence  => _date($competence),
            processed_at => _date_time(_at($inf, 'dhProc')),
            dps_number  => _at($inf_dps, 'nDPS') // '-',
            dps_series  => _at($inf_dps, 'serie') // '-',
            dps_issued_at => _date_time(_at($inf_dps, 'dhEmi')),
            issuer      => _describe($CODES{tpEmit}, $tp_emit),
            status      => _describe($CODES{cStat}, _at($inf, 'cStat'), 40),
            purpose     => _describe($CODES{finNFSe}, _at($dps_ibs, 'finNFSe'), 40),
        },
        provider => $provider,
        taker    => $taker,
        recipient => $recipient,
        intermediary => $intermediary,
        service => {
            tax_code             => $tax_code,
            nbs                  => $nbs,
            location             => _location(
                _at($inf, 'xLocPrestacao'),
                _at($serv, 'locPrest/cLocPrestacao'),
                _at($serv, 'locPrest/cPaisPrestacao'),
            ),
            tax_code_description => _clip(_at($inf, 'xTribMun') // _at($inf, 'xTribNac') // '-', 170),
            description          => _clip(_at($c_serv, 'xDescServ') // '-', 1300),
        },
        municipal_tax => $municipal_tax,
        federal_tax   => $federal_tax,
        ibs_cbs       => $ibs_cbs,
        totals => {
            service                => _money(_at($dps_vals, 'vServPrest/vServ')),
            unconditional_discount => _money(_at($dps_vals, 'vDescCondIncond/vDescIncond')),
            conditional_discount   => _money(_at($dps_vals, 'vDescCondIncond/vDescCond')),
            withholdings           => _money(_at($nfse_vals, 'vTotalRet')),
            net                    => _money(_at($nfse_vals, 'vLiq')),
            ibs_cbs                => _money(_sum($ibs_total, $cbs_total) // 0),
            net_with_ibs_cbs       => _money(_at($ibs_tot, 'vTotNF') // 0),
        },
        additional_information => $additional,
        stub => "$number / $access_key",
        status => $status,
    };
}


sub _parse_xml {
    my ($xml) = @_;
    my $copy = $xml;
    $copy =~ s/\sxmlns(?::[A-Za-z0-9_.-]+)?\s*=\s*"[^"]*"//g;
    $copy =~ s/\sxmlns(?::[A-Za-z0-9_.-]+)?\s*=\s*'[^']*'//g;
    $copy =~ s{<(/?)[A-Za-z0-9_.-]+:}{<$1}g;
    return XML::LibXML->load_xml(string => $copy, no_blanks => 1);
}

sub _node {
    my ($node, $path) = @_;
    return undef unless $node;
    my $cur = $node;
    for my $part (split m{/}, $path) {
        my @found = $cur->findnodes('./' . $part);
        return undef unless @found;
        $cur = $found[0];
    }
    return $cur;
}

sub _at {
    my ($node, $path) = @_;
    return undef unless $node;

    if ($path =~ /\A\@(.+)\z/) {
        return $node->getAttribute($1);
    }
    if ($path =~ m{\A(.+)/\@([^/]+)\z}) {
        my $n = _node($node, $1);
        return $n ? $n->getAttribute($2) : undef;
    }

    my $n = _node($node, $path);
    return undef unless $n;
    my $text = $n->textContent;
    return undef unless defined $text;
    $text =~ s/\r\n?/\n/g;
    $text =~ s/\A[ \t\n]+//;
    $text =~ s/[ \t\n]+\z//;
    return length($text) ? $text : undef;
}

sub _party {
    my ($node) = @_;
    my $end  = _node($node, 'end');
    my $nac  = _node($end, 'endNac');
    my $ext  = _node($end, 'endExt');
    my $city_code = _at($nac, 'cMun');
    my $street = join(', ', grep { defined && length } map { _at($end, $_) } qw(xLgr nro xCpl xBairro));
    my $foreign_city = _at($ext, 'xCidade');

    return {
        tax_id => _format_tax_id($node),
        municipal_registration => _at($node, 'IM') // '-',
        phone  => _phone(_at($node, 'fone')),
        name   => _clip(_at($node, 'xNome') // '-', 77),
        city   => _clip(
            _city_label($city_code)
                // ($foreign_city
                    ? "$foreign_city / " . (_at($ext, 'cPais') // '')
                    : ($city_code // '-')),
            37,
        ),
        city_code_zip => $city_code
            ? _ibge_code($city_code) . ' / ' . (_zip(_at($nac, 'CEP')) // '-')
            : (_at($ext, 'cEndPost') ? _at($ext, 'cEndPost') . ' (ext)' : '-'),
        address => length($street) ? _clip($street, 77) : '-',
        email   => _at($node, 'email') // '-',
    };
}

sub _party_emit {
    my ($emit) = @_;
    my $nac = _node($emit, 'enderNac');
    my $city_code = _at($nac, 'cMun');
    my $street = join(', ', grep { defined && length } map { _at($nac, $_) } qw(xLgr nro xCpl xBairro));

    return {
        tax_id => _format_tax_id($emit),
        municipal_registration => _at($emit, 'IM') // '-',
        phone  => _phone(_at($emit, 'fone')),
        name   => _clip(_at($emit, 'xNome') // '-', 77),
        city   => _clip(_city_label($city_code) // '-', 37),
        city_code_zip => $city_code
            ? _ibge_code($city_code) . ' / ' . (_zip(_at($nac, 'CEP')) // '-')
            : '-',
        address => length($street) ? _clip($street, 77) : '-',
        email   => _at($emit, 'email') // '-',
    };
}

sub _merge_party {
    my ($base, $override) = @_;
    for my $key (keys %$override) {
        my $value = $override->{$key};
        $base->{$key} = $value if defined $value && $value ne '-';
    }
    return $base;
}

sub _describe {
    my ($table, $code, $limit) = @_;
    return '-' unless defined $code && length $code;
    my $text = exists $table->{$code} ? $table->{$code} : $code;
    return defined $limit ? _clip($text, $limit) : $text;
}

sub _clip {
    my ($text, $limit) = @_;
    return $text unless defined $text;
    return $text if length($text) <= $limit;
    return substr($text, 0, $limit - 3) . '...';
}

sub _number {
    my ($value) = @_;
    return undef unless defined $value && $value =~ /\A-?\d+(?:\.\d+)?\z/;
    return 0 + $value;
}

sub _sum {
    my (@values) = @_;
    my @present = grep { defined } map { _number($_) } @values;
    return undef unless @present;
    my $sum = 0;
    $sum += $_ for @present;
    return $sum;
}

sub _brl {
    my ($number) = @_;
    my $text = sprintf('%.2f', $number);
    my ($int, $dec) = split /\./, $text, 2;
    $int = reverse $int;
    $int =~ s/(\d{3})(?=\d)/$1./g;
    $int = reverse $int;
    return "$int,$dec";
}

sub _money {
    my ($value) = @_;
    my $number = ref $value ? $value : _number($value);
    return '-' unless defined $number;
    return 'R$ ' . _brl($number);
}

sub _percent {
    my ($value) = @_;
    my $number = _number($value);
    return '-' unless defined $number;
    return _brl($number) . ' %';
}

sub _date {
    my ($value) = @_;
    return '-' unless defined $value && $value =~ /\A(\d{4})-(\d{2})-(\d{2})/;
    return "$3/$2/$1";
}

sub _date_time {
    my ($value) = @_;
    return '-' unless defined $value
        && $value =~ /\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/;
    return "$3/$2/$1 $4:$5:$6";
}

sub _format_tax_id {
    my ($party) = @_;
    my $cnpj = _at($party, 'CNPJ');
    if (defined $cnpj && $cnpj =~ /\A\d{14}\z/) {
        $cnpj =~ s/\A(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})\z/$1.$2.$3\/$4-$5/;
        return $cnpj;
    }
    my $cpf = _at($party, 'CPF');
    if (defined $cpf && $cpf =~ /\A\d{11}\z/) {
        $cpf =~ s/\A(\d{3})(\d{3})(\d{3})(\d{2})\z/$1.$2.$3-$4/;
        return $cpf;
    }
    return _at($party, 'NIF') // $cnpj // $cpf // '-';
}

sub _phone {
    my ($value) = @_;
    return '-' unless defined $value && length $value;
    return $value if $value =~ /\A\s*\+/;
    (my $digits = $value) =~ s/\D//g;
    if (length($digits) == 10) {
        $digits =~ s/\A(\d{2})(\d{4})(\d{4})\z/($1) $2-$3/;
        return $digits;
    }
    if (length($digits) == 11) {
        $digits =~ s/\A(\d{2})(\d{5})(\d{4})\z/($1) $2-$3/;
        return $digits;
    }
    return $value;
}

sub _zip {
    my ($value) = @_;
    return undef unless defined $value;
    if ($value =~ /\A(\d{2})(\d{3})(\d{3})\z/) {
        return "$1.$2-$3";
    }
    return $value;
}

sub _ibge_code {
    my ($code) = @_;
    return $code unless defined $code;
    $code =~ s/\A(\d{2})(\d{5})\z/$1.$2/;
    return $code;
}

sub _uf_from_code {
    my ($code) = @_;
    return undef unless defined $code && $code =~ /\A(\d{2})/;
    return $UF{$1};
}

sub _city_label {
    my ($code) = @_;
    return undef unless defined $code && length $code;

    my ($city, $uf) = IBGE::Municipios::nome($code);
    return "$city / $uf" if defined $city && defined $uf;

    my $fallback_uf = _uf_from_code($code);
    return _ibge_code($code) . ($fallback_uf ? " / $fallback_uf" : '');
}

sub _location {
    my ($city, $city_code, $country) = @_;
    return '-' unless defined $city && length $city;
    my $uf = _uf_from_code($city_code) // '-';
    return _clip("$city / $uf / " . ($country // '-'), 42);
}

sub _any_filled {
    my (@values) = @_;
    return scalar grep { defined $_ && $_ ne '-' } @values;
}

sub _approximate_taxes {
    my ($tot_trib) = @_;
    my $value = sub {
        my ($amount_path, $percent_path) = @_;
        my $amount = _at($tot_trib, $amount_path);
        return _money($amount) if defined $amount;
        my $share = _at($tot_trib, $percent_path);
        return _percent($share) if defined $share;
        return '-';
    };
    return 'Totais aproximados dos Tributos cfe. Lei n° 12.741/2012: '
        . 'Federais: '   . $value->('vTotTrib/vTotTribFed', 'pTotTrib/pTotTribFed') . '; '
        . 'Estaduais: '  . $value->('vTotTrib/vTotTribEst', 'pTotTrib/pTotTribEst') . '; '
        . 'Municipais: ' . $value->('vTotTrib/vTotTribMun', 'pTotTrib/pTotTribMun') . ';';
}


# monta o PDF.
sub draw {
    my ($data, %opts) = @_;

    eval { require PDF::API2; 1 }
        or croak 'DANFSe: o módulo PDF::API2 é necessário para gerar o PDF (cpanm PDF::API2): ' . $@;
    eval { require QRCode::Encoder; QRCode::Encoder->import('qr_encode'); 1 }
        or croak 'DANFSe: o módulo QRCode::Encoder é necessário para o QR Code (cpanm QRCode::Encoder): ' . $@;

    my $pdf = PDF::API2->new;
    my $page = $pdf->page;
    $page->size([PAGE_W * CM, PAGE_H * CM]);

    my $regular = $opts{font_regular}
        ? $pdf->ttfont($opts{font_regular})
        : $pdf->font('Helvetica');
    my $bold = $opts{font_bold}
        ? $pdf->ttfont($opts{font_bold})
        : $pdf->font('Helvetica-Bold');

    # PDF::API2 vai adicionando os streams na pagina, entao botamos graficos
    # primeiro e depois texto, assim as caixas sao desenhadas por baixo.
    my $gfx  = $page->graphics;
    my $text = $page->text;

    my $ctx = {
        pdf   => $pdf,
        page  => $page,
        gfx   => $gfx,
        text  => $text,
        fonts => { regular => $regular, bold => $bold },
        ttf   => ($opts{font_regular} || $opts{font_bold}) ? 1 : 0,
    };

    _rect($ctx, 0.2, 0.2, PAGE_W - 0.4, PAGE_H - 0.4, border => 1);

    my $y = _header($ctx, $data);
    $y = _identification($ctx, $data, $y);
    $y = _provider($ctx, $data, $y);

    my $municipal_height = $data->{municipal_tax}
        ? 1.29
          + ($data->{municipal_tax}{show_regime_row}  ? 0.65 : 0)
          + ($data->{municipal_tax}{show_benefit_row} ? 0.65 : 0)
        : 0.32;
    my $federal_height = $data->{federal_tax}{show_pis_cofins} ? 1.3 : 0.65;
    my $fixed_after_service = $municipal_height + $federal_height + 2.58 + 1.37 + 0.41;
    my $stub_top = 28.1;

    $y = _party_block($ctx, 'TOMADOR / ADQUIRENTE',
        'TOMADOR/ADQUIRENTE DA OPERAÇÃO NÃO IDENTIFICADO NA NFS-e', $data->{taker}, $y);
    $y = _recipient($ctx, $data, $y);
    $y = _party_block($ctx, 'INTERMEDIÁRIO DA OPERAÇÃO',
        'INTERMEDIÁRIO DA OPERAÇÃO NÃO IDENTIFICADO NA NFS-e', $data->{intermediary}, $y);

    my $service_head = 0.65 + 0.4;
    my $free = $stub_top - $y - $service_head - $fixed_after_service;
    my $description_lines = _wrap($ctx, $data->{service}{description}, 7, 'regular', $WIDTH - 0.2);
    my $information_lines = _wrap($ctx, $data->{additional_information}, 7, 'regular', $WIDTH - 0.2);
    my $need = sub { return scalar(@{ $_[0] }) * $LINE_HEIGHT + 0.2; };

    my $information_need = max(0.39, $need->($information_lines) + 0.35);
    my $description_height = min(
        max(0.64, $need->($description_lines) + 0.3),
        max(0.64, $free - $information_need),
    );

    $y = _service($ctx, $data, $y, $description_height, $description_lines);
    $y = _municipal_tax($ctx, $data, $y);
    $y = _federal_tax($ctx, $data, $y);
    $y = _ibs_cbs($ctx, $data, $y);
    $y = _totals($ctx, $data, $y);
    _information($ctx, $information_lines, $y, $stub_top - $y);
    _stub($ctx, $data, $stub_top);

    _watermark($ctx, $data->{status} eq 'cancelled' ? 'CANCELADA' : 'SUBSTITUÍDA')
        if $data->{status};

    return $pdf->to_string;
}

sub _y {
    my ($top) = @_;
    return (PAGE_H - $top) * CM;
}

sub _safe {
    my ($ctx, $text) = @_;
    return '' unless defined $text;
    $text =~ s/[\r\n\t]+/ /g;
    return $text if $ctx->{ttf};
    my $encoded = eval { Encode::encode('cp1252', $text, Encode::FB_CROAK) };
    return $encoded if defined $encoded;
    $text =~ s/[^\x00-\x7F]/?/g;
    return $text;
}

sub _width {
    my ($ctx, $text, $size, $font_key) = @_;
    return 0 unless defined $text && length $text;
    return $ctx->{text}->text_width(
        _safe($ctx, $text),
        font => $ctx->{fonts}{$font_key},
        size => $size,
    ) / CM;
}

sub _text {
    my ($ctx, $text, $x, $top, $size, $font_key, $color) = @_;
    return unless defined $text && length $text;
    my $t = $ctx->{text};
    $t->font($ctx->{fonts}{$font_key}, $size);
    $t->fill_color($color // $BLACK);
    $t->translate($x * CM, _y($top));
    $t->text(_safe($ctx, $text));
}

sub _centered {
    my ($ctx, $text, $center, $top, $size, $font_key, $color) = @_;
    my $width = _width($ctx, $text, $size, $font_key);
    _text($ctx, $text, $center - $width / 2, $top, $size, $font_key, $color);
}

sub _fit {
    my ($ctx, $text, $size, $font_key, $width) = @_;
    return '' unless defined $text;
    return $text if _width($ctx, $text, $size, $font_key) <= $width;
    my $end = length $text;
    $end-- while $end > 0
        && _width($ctx, substr($text, 0, $end) . '...', $size, $font_key) > $width;
    my $cut = substr($text, 0, $end);
    $cut =~ s/\s+\z//;
    return $cut . '...';
}

sub _wrap {
    my ($ctx, $text, $size, $font_key, $width) = @_;
    $text = '' unless defined $text;
    $text =~ s/\n{3,}/\n\n/g;
    my @out;
    for my $paragraph (split /\n/, $text, -1) {
        my @words = grep { length } split /[ \t]+/, $paragraph;
        if (!@words) {
            push @out, '';
            next;
        }
        my $line = '';
        for my $word (@words) {
            my $candidate = length($line) ? "$line $word" : $word;
            if (_width($ctx, $candidate, $size, $font_key) <= $width) {
                $line = $candidate;
                next;
            }
            push @out, $line if length $line;
            $line = _width($ctx, $word, $size, $font_key) <= $width
                ? $word
                : _fit($ctx, $word, $size, $font_key, $width);
        }
        push @out, $line if length $line;
    }
    return \@out;
}

sub _rect {
    my ($ctx, $x, $top, $width, $height, %opts) = @_;
    my $gfx = $ctx->{gfx};
    my $x1 = $x * CM;
    my $y1 = _y($top + $height);
    my $x2 = ($x + $width) * CM;
    my $y2 = _y($top);

    if ($opts{fill}) {
        $gfx->fill_color($opts{fill});
        $gfx->rectangle($x1, $y1, $x2, $y2);
        $gfx->fill;
    }
    if ($opts{border}) {
        $gfx->line_width($opts{border});
        $gfx->stroke_color($BLACK);
        $gfx->rectangle($x1, $y1, $x2, $y2);
        $gfx->stroke;
    }
}

sub _line {
    my ($ctx, $top) = @_;
    my $gfx = $ctx->{gfx};
    $gfx->line_width(0.5);
    $gfx->stroke_color($BLACK);
    $gfx->move($LEFT * CM, _y($top));
    $gfx->line(($LEFT + $WIDTH) * CM, _y($top));
    $gfx->stroke;
}

sub _vline {
    my ($ctx, $x, $top, $height) = @_;
    my $gfx = $ctx->{gfx};
    $gfx->line_width(0.5);
    $gfx->stroke_color($BLACK);
    $gfx->move($x * CM, _y($top));
    $gfx->line($x * CM, _y($top + $height));
    $gfx->stroke;
}

sub _title {
    my ($ctx, $text, $top, $height, $width) = @_;
    $height //= 0.63;
    $width  //= $COL_WIDTH;
    return unless defined $text && length $text;
    _rect($ctx, $LEFT, $top, $width, $height, fill => $SHADE);
    _text($ctx, $text, $LEFT + 0.05, $top + 0.28, 7, 'bold');
}

sub _field {
    my ($ctx, $x, $top, $width, $label, $value, %opts) = @_;
    my $height = $opts{height} // 0.63;
    _rect($ctx, $x, $top, $width, $height, fill => $SHADE) if $opts{shade};
    my $label_size = $opts{caps} ? 7 : 6;
    _text($ctx, _fit($ctx, $label, $label_size, 'bold', $width - 0.1),
        $x + 0.05, $top + 0.27, $label_size, 'bold');
    _text($ctx, _fit($ctx, $value, 7, 'regular', $width - 0.1),
        $x + 0.05, $top + 0.55, 7, 'regular');
}

sub _qr {
    my ($ctx, $content, $x, $top, $size) = @_;
    my $encoded = qr_encode($content, level => 'M');
    my $matrix = $encoded->{matrix};
    my $count = scalar @$matrix;
    my $module = $size / $count;
    for my $row (0 .. $count - 1) {
        for my $col (0 .. $count - 1) {
            next unless $matrix->[$row][$col] & 1;
            _rect($ctx,
                $x + $col * $module,
                $top + $row * $module,
                $module + 0.01,
                $module + 0.01,
                fill => $BLACK,
            );
        }
    }
}

sub _header {
    my ($ctx, $data) = @_;
    _rect($ctx, $LEFT, 0.3, $WIDTH, 1.16, fill => $SHADE);

    my $center = 5.41 + 10.19 / 2;
    _centered($ctx, 'DANFSe v2.0', $center, 0.68, 9, 'bold');
    _centered($ctx, 'Documento Auxiliar da NFS-e', $center, 1.04, 9, 'bold');
    _centered($ctx, 'NFS-e SEM VALIDADE JURÍDICA', $center, 1.38, 9, 'bold', $RED)
        if $data->{header}{testing};

    _text($ctx, 'Município: ' . $data->{header}{city}, 15.62, 0.66, 8, 'regular')
        if length $data->{header}{city};
    _text($ctx, 'Ambiente Gerador: ' . $data->{header}{generator}, 15.62, 0.95, 6, 'regular');
    _text($ctx, 'Tipo de Ambiente: ' . $data->{header}{environment}, 15.62, 1.19, 6, 'regular');
    return 1.48;
}

sub _identification {
    my ($ctx, $data, $y) = @_;
    my $id = $data->{identification};
    _line($ctx, $y);
    _field($ctx, $COL[0], $y, 15.3, 'CHAVE DE ACESSO DA NFS-e', $data->{access_key},
        caps => 1, height => 0.77);

    _field($ctx, $COL[0], 2.27, $COL_WIDTH, 'NÚMERO DA NFS-e', $id->{number}, caps => 1);
    _field($ctx, $COL[1], 2.27, $COL_WIDTH, 'COMPETÊNCIA DA NFS-e', $id->{competence}, caps => 1);
    _field($ctx, $COL[2], 2.27, $COL_WIDTH, 'DATA E HORA DA EMISSÃO DA NFS-e', $id->{processed_at}, caps => 1);

    _field($ctx, $COL[0], 2.96, $COL_WIDTH, 'NÚMERO DA DPS', $id->{dps_number}, caps => 1);
    _field($ctx, $COL[1], 2.96, $COL_WIDTH, 'SÉRIE DA DPS', $id->{dps_series}, caps => 1);
    _field($ctx, $COL[2], 2.96, $COL_WIDTH, 'DATA E HORA DA EMISSÃO DA DPS', $id->{dps_issued_at}, caps => 1);

    _field($ctx, $COL[0], 3.65, $COL_WIDTH, 'EMITENTE DA NFS-e', $id->{issuer}, caps => 1, shade => 1);
    _field($ctx, $COL[1], 3.65, $COL_WIDTH, 'SITUAÇÃO DA NFS-e', $id->{status}, caps => 1);
    _field($ctx, $COL[2], 3.65, $COL_WIDTH, 'FINALIDADE', $id->{purpose}, caps => 1);

    _qr($ctx, $data->{qr_code_url}, 17.48, 1.67, 1.52);
    _paragraph($ctx,
        'A autenticidade desta NFS-e pode ser verificada pela leitura deste código QR ou pela consulta da chave de acesso no portal nacional da NFS-e',
        15.8, 3.36, 4.72, 6, 3,
    );
    return 4.34;
}

sub _party_rows {
    my ($ctx, $title, $party, $y, $with_registration) = @_;
    $with_registration //= 1;
    _line($ctx, $y);
    _title($ctx, $title, $y);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'CNPJ / CPF / NIF', $party->{tax_id});
    _field($ctx, $COL[2], $y, $COL_WIDTH, 'Indicador Municipal (Inscrição)', $party->{municipal_registration})
        if $with_registration;
    _field($ctx, $COL[3], $y, $COL_WIDTH, 'Telefone', $party->{phone});

    _field($ctx, $COL[0], $y + 0.64, $WIDE, 'Nome / Nome Empresarial', $party->{name});
    _field($ctx, $COL[2], $y + 0.64, $COL_WIDTH, 'Município / Sigla UF', $party->{city});
    _field($ctx, $COL[3], $y + 0.64, $COL_WIDTH, 'Código IBGE / CEP', $party->{city_code_zip});
    _field($ctx, $COL[0], $y + 1.3, $WIDE, 'Endereço', $party->{address});
    _field($ctx, $COL[2], $y + 1.3, $WIDE, 'E-mail', $party->{email});
    return $y + 1.94;
}

sub _provider {
    my ($ctx, $data, $y) = @_;
    $y = _party_rows($ctx, 'PRESTADOR / FORNECEDOR', $data->{provider}, $y);
    _field($ctx, $COL[0], $y, $COL_WIDTH, 'Simples Nacional na Data de Competência', $data->{provider}{simples_nacional});
    _field($ctx, $COL[1], $y, $WIDE, 'Regime de Apuração Tributária pelo SN', $data->{provider}{simples_regime});
    return $y + 0.64;
}

sub _party_block {
    my ($ctx, $title, $missing, $party, $y) = @_;
    return _party_rows($ctx, $title, $party, $y) if $party;
    _line($ctx, $y);
    _centered($ctx, $missing, $LEFT + $WIDTH / 2, $y + 0.23, 7, 'regular');
    return $y + 0.32;
}

sub _recipient {
    my ($ctx, $data, $y) = @_;
    if (defined $data->{recipient} && !ref $data->{recipient} && $data->{recipient} eq 'taker') {
        _line($ctx, $y);
        _centered($ctx, 'O DESTINATÁRIO É O PRÓPRIO TOMADOR/ADQUIRENTE DA OPERAÇÃO',
            $LEFT + $WIDTH / 2, $y + 0.23, 7, 'regular');
        return $y + 0.32;
    }
    if (!$data->{recipient}) {
        return _party_block($ctx, '', 'DESTINATÁRIO DA OPERAÇÃO NÃO IDENTIFICADO NA NFS-e', undef, $y);
    }
    my %recipient = %{ $data->{recipient} };
    delete $recipient{municipal_registration};
    return _party_rows($ctx, 'DESTINATÁRIO DA OPERAÇÃO', \%recipient, $y, 0);
}

sub _service {
    my ($ctx, $data, $y, $height, $lines) = @_;
    my $service = $data->{service};
    _line($ctx, $y);
    _title($ctx, 'SERVIÇO PRESTADO', $y);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'Código de Tributação Nacional/Municipal', $service->{tax_code});
    _field($ctx, $COL[2], $y, $COL_WIDTH, 'Código da NBS', $service->{nbs});
    _field($ctx, $COL[3], $y, $COL_WIDTH, 'Local da Prestação / Sigla UF / País', $service->{location});

    _text($ctx, _fit($ctx, $service->{tax_code_description}, 7, 'regular', $WIDTH - 0.2),
        $LEFT + 0.1, $y + 0.9, 7, 'regular');

    my $top = $y + 1.05;
    _text($ctx, 'Descrição do Serviço', $LEFT + 0.1, $top + 0.22, 6, 'bold');

    my $room = max(1, int(($height - 0.32) / $LINE_HEIGHT));
    my @shown = @$lines;
    if (@shown > $room) {
        @shown = (@shown[0 .. $room - 2], ($shown[$room - 1] // '') . '...');
    }
    for my $index (0 .. $#shown) {
        _text($ctx, $shown[$index], $LEFT + 0.1, $top + 0.5 + $index * $LINE_HEIGHT, 7, 'regular');
    }
    return $top + $height;
}

sub _municipal_tax {
    my ($ctx, $data, $y) = @_;
    my $tax = $data->{municipal_tax};
    if (!$tax) {
        _line($ctx, $y);
        _centered($ctx, 'TRIBUTAÇÃO MUNICIPAL (ISSQN) - OPERAÇÃO NÃO SUJEITA AO ISSQN',
            $LEFT + $WIDTH / 2, $y + 0.23, 7, 'regular');
        return $y + 0.32;
    }

    _line($ctx, $y);
    _title($ctx, 'TRIBUTAÇÃO MUNICIPAL (ISSQN)', $y);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'Tipo de Tributação do ISSQN', $tax->{taxation});
    _field($ctx, $COL[2], $y, $WIDE, 'Município / Sigla UF / País de Incidência do ISSQN', $tax->{incidence});

    my $row = $y + 0.65;
    if ($tax->{show_regime_row}) {
        _field($ctx, $COL[0], $row, $COL_WIDTH, 'Regime Especial de Tributação do ISSQN', $tax->{special_regime});
        _field($ctx, $COL[1], $row, $COL_WIDTH, 'Tipo de Imunidade do ISSQN', $tax->{immunity});
        _field($ctx, $COL[2], $row, $COL_WIDTH, 'Suspensão da Exigibilidade do ISSQN', $tax->{suspension});
        _field($ctx, $COL[3], $row, $COL_WIDTH, 'Número Processo Suspensão', $tax->{suspension_process});
        $row += 0.65;
    }
    if ($tax->{show_benefit_row}) {
        _field($ctx, $COL[0], $row, $COL_WIDTH, 'Benefício Municipal', $tax->{benefit});
        _field($ctx, $COL[1], $row, $COL_WIDTH, 'Cálculo do BM', $tax->{benefit_amount});
        _field($ctx, $COL[2], $row, $COL_WIDTH, 'Total Deduções/Reduções', $tax->{deductions});
        _field($ctx, $COL[3], $row, $COL_WIDTH, 'Desconto Incondicionado', $tax->{unconditional_discount});
        $row += 0.65;
    }
    _field($ctx, $COL[0], $row, $COL_WIDTH, 'BC ISSQN', $tax->{base});
    _field($ctx, $COL[1], $row, $COL_WIDTH, 'Alíquota Aplicada', $tax->{rate});
    _field($ctx, $COL[2], $row, $COL_WIDTH, 'Retenção do ISSQN', $tax->{withholding});
    _field($ctx, $COL[3], $row, $COL_WIDTH, 'ISSQN Apurado', $tax->{amount});
    return $row + 0.65;
}

sub _federal_tax {
    my ($ctx, $data, $y) = @_;
    my $tax = $data->{federal_tax};
    _line($ctx, $y);
    _title($ctx, 'TRIBUTAÇÃO FEDERAL (EXCETO CBS)', $y);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'IRRF', $tax->{income_tax});
    _field($ctx, $COL[2], $y, $COL_WIDTH, 'Contribuição Previdenciária - Retida', $tax->{social_security});
    _field($ctx, $COL[3], $y, $COL_WIDTH, 'Contribuições Sociais - Retidas', $tax->{social_contributions});
    return $y + 0.65 unless $tax->{show_pis_cofins};

    _field($ctx, $COL[0], $y + 0.65, $COL_WIDTH, 'PIS - Débito Apuração Própria', $tax->{pis});
    _field($ctx, $COL[1], $y + 0.65, $COL_WIDTH, 'COFINS - Débito Apuração Própria', $tax->{cofins});
    _field($ctx, $COL[2], $y + 0.65, $WIDE, 'Descrição Contrib. Sociais - Retidas', $tax->{social_contributions_description});
    return $y + 1.3;
}

sub _ibs_cbs {
    my ($ctx, $data, $y) = @_;
    my $tax = $data->{ibs_cbs};
    _line($ctx, $y);
    _title($ctx, 'TRIBUTAÇÃO IBS/CBS', $y);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'CST / cClassTrib', $tax->{cst_classification});
    _field($ctx, $COL[2], $y, $WIDE, 'Indicador de Operação / Código IBGE Incidência / Município Incidência / Sigla UF', $tax->{operation});

    _field($ctx, $COL[0], $y + 0.64, $COL_WIDTH, 'Exclusões e Reduções da Base de Cálculo', $tax->{exclusions});
    _field($ctx, $COL[1], $y + 0.64, $COL_WIDTH, 'Base de Cálculo Após Exclusões e Reduções', $tax->{base});
    _field($ctx, $COL[2], $y + 0.64, $COL_WIDTH, 'Red. Alíquota IBS / Red. Alíquota CBS', $tax->{rate_reductions});
    _field($ctx, $COL[3], $y + 0.64, $COL_WIDTH, 'Alíquota - IBS UF / IBS Mun', $tax->{ibs_rates});

    _field($ctx, $COL[0], $y + 1.29, $COL_WIDTH, 'Alíq. Efetiva Municipal - IBS', $tax->{municipal_effective_rate});
    _field($ctx, $COL[1], $y + 1.29, $COL_WIDTH, 'Valor Apurado Municipal - IBS', $tax->{municipal_amount});
    _field($ctx, $COL[2], $y + 1.29, $COL_WIDTH, 'Alíq. Efetiva Estadual - IBS', $tax->{state_effective_rate});
    _field($ctx, $COL[3], $y + 1.29, $COL_WIDTH, 'Valor Apurado Estadual - IBS', $tax->{state_amount});

    _field($ctx, $COL[0], $y + 1.94, $COL_WIDTH, 'Valor Total Apurado - IBS', $tax->{ibs_total});
    _field($ctx, $COL[1], $y + 1.94, $COL_WIDTH, 'Alíquota - CBS', $tax->{cbs_rate});
    _field($ctx, $COL[2], $y + 1.94, $COL_WIDTH, 'Alíquota Efetiva - CBS', $tax->{cbs_effective_rate});
    _field($ctx, $COL[3], $y + 1.94, $COL_WIDTH, 'Valor Total Apurado - CBS', $tax->{cbs_amount});
    return $y + 2.58;
}

sub _totals {
    my ($ctx, $data, $y) = @_;
    my $total = $data->{totals};
    _line($ctx, $y);
    _title($ctx, 'VALOR TOTAL DA NFS-e', $y, 0.69);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'VALOR DA OPERAÇÃO / SERVIÇO', $total->{service}, caps => 1, height => 0.69);
    _field($ctx, $COL[2], $y, $COL_WIDTH, 'Desconto Incondicionado', $total->{unconditional_discount}, height => 0.69);
    _field($ctx, $COL[3], $y, $COL_WIDTH, 'Desconto Condicionado', $total->{conditional_discount}, height => 0.69);

    _field($ctx, $COL[0], $y + 0.69, $COL_WIDTH, 'Total das Retenções (ISSQN / Federais)', $total->{withholdings}, height => 0.68);
    _field($ctx, $COL[1], $y + 0.69, $COL_WIDTH, 'VALOR LÍQUIDO DA NFS-e', $total->{net}, caps => 1, height => 0.68);
    _field($ctx, $COL[2], $y + 0.69, $COL_WIDTH, 'Total do IBS/CBS', $total->{ibs_cbs}, height => 0.68);
    _field($ctx, $COL[3], $y + 0.69, $COL_WIDTH, 'VALOR LÍQUIDO DA NFS-e + IBS/CBS', $total->{net_with_ibs_cbs},
        caps => 1, height => 0.68, shade => 1);
    return $y + 1.37;
}

sub _information {
    my ($ctx, $lines, $y, $height) = @_;
    _line($ctx, $y);
    _title($ctx, 'INFORMAÇÕES COMPLEMENTARES', $y, 0.41, $WIDTH);

    my $room = max(1, int(($height - 0.85) / $LINE_HEIGHT));
    my @shown = @$lines;
    if (@shown > $room) {
        my @head = $room >= 3 ? @$lines[0 .. $room - 3] : ();
        my $ellipsis = ($lines->[$room - 2] // '') . '...';
        @shown = (@head, $ellipsis, $lines->[-1]);
    }
    for my $index (0 .. $#shown) {
        _text($ctx, $shown[$index], $LEFT + 0.1, $y + 1.0 + $index * $LINE_HEIGHT, 7, 'regular');
    }
}

sub _stub {
    my ($ctx, $data, $y) = @_;
    _rect($ctx, $LEFT, $y, $WIDTH, 0.67, border => 0.5);
    _vline($ctx, $COL[1] - 0.01, $y, 0.67);
    _vline($ctx, $COL[2] - 0.01, $y, 0.67);
    _field($ctx, $COL[0], $y, $COL_WIDTH, 'DATA CIENTIFICAÇÃO:', '', caps => 1);
    _field($ctx, $COL[1], $y, $COL_WIDTH, 'IDENTIFICAÇÃO E ASSINATURA', '', caps => 1);
    _field($ctx, $COL[2], $y, $WIDE, 'N° NFS-e / CHAVE NFS-e', $data->{stub}, caps => 1);
}

sub _paragraph {
    my ($ctx, $text, $x, $top, $width, $size, $max_lines) = @_;
    my $lines = _wrap($ctx, $text, $size, 'regular', $width);
    my @shown = @$lines[0 .. min($#$lines, $max_lines - 1)];
    for my $index (0 .. $#shown) {
        _text($ctx, $shown[$index], $x, $top + 0.2 + $index * 0.22, $size, 'regular');
    }
}

sub _watermark {
    my ($ctx, $text) = @_;
    my $t = $ctx->{text};
    $t->font($ctx->{fonts}{regular}, 90);
    $t->fill_color($WATERMARK);
    $t->transform(
        translate => [(PAGE_W / 2) * CM, (PAGE_H / 2) * CM],
        rotate    => 55,
    );
    $t->text(_safe($ctx, $text), align => 'center');
}

1;

__END__

=encoding utf8

=head1 NAME

Business::BR::NFSe::DANFSe - Geração local do DANFSe v2.0 a partir do XML da NFS-e

=head1 SYNOPSIS

    use Business::BR::NFSe;

    my $nfse = Business::BR::NFSe->new(...);
    my $pdf  = $nfse->danfse($chave_de_acesso);             # consulta o ADN
    my $pdf2 = $nfse->danfse(undef, xml => $xml, events => \@eventos);

=head1 DESCRIÇÃO

Implementa o modelo do Anexo I da NT SE/CGNFS-e nº 008 (v1.02) para o DANFSe
v2.0. Desde 03/08/2026 a API nacional não gera mais o PDF; o sistema emissor
gera a partir do XML da NFS-e e dos eventos (cancelamento, substituição...).

Este módulo não é usado diretamente na maioria dos casos: C<danfse()> em
L<Business::BR::NFSe> consulta o ADN e chama C<render()>.

Os nomes de municípios vêm de L<IBGE::Municipios> (código de 7 dígitos ->
nome/UF).

=head2 Dependências opcionais

Só são carregadas quando o PDF é realmente gerado:

=over 4

=item XML::LibXML - leitura do XML da NFS-e e dos eventos

=item PDF::API2 - desenho do PDF

=item QRCode::Encoder - QR Code em Perl puro (requer Perl 5.24+)

=back

As fontes padrão são Helvetica/Helvetica-Bold (métricas equivalentes às da
Arial). Para embutir Liberation Sans, informe C<font_regular> e C<font_bold>
com os caminhos dos arquivos TTF.

=cut

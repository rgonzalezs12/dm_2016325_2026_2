"""Rutas parámetros y tablas de códigos del SIH CNES IBGE y CID-10"""

from pathlib import Path

import pandas as pd

# -- rutas
CARPETA = Path(__file__).resolve().parent
DATOS = CARPETA / "datos"
CACHE_PYSUS = DATOS / "pysus_cache"
SIH_FILTRADO = DATOS / "sih_e66"
EXTERNOS = DATOS / "externos"
PROCESADOS = DATOS / "procesados"
MODELOS = DATOS / "modelos"
RESULTADOS = CARPETA / "resultados"
TABLAS = RESULTADOS / "tablas"
FIGURAS = RESULTADOS / "figuras"
MANIFIESTO = RESULTADOS / "descarga_manifiesto.csv"
DICCIONARIO_SIH = CARPETA / "diccionario_sih_rd.csv"

# -- periodo y estados
ANIOS = (2024, 2025)
MESES = tuple(range(1, 13))
UFS = (
    "RO", "AC", "AM", "RR", "PA", "AP", "TO",
    "MA", "PI", "CE", "RN", "PB", "PE", "AL", "SE", "BA",
    "MG", "ES", "RJ", "SP",
    "PR", "SC", "RS",
    "MS", "MT", "GO", "DF",
)

# -- enfermedad
ENFERMEDAD = "Obesidad"
CID_PREFIJOS = ("E66",)

# -- fuentes externas
MES_CNES = (2025, 12)
ANIOS_POBLACION = (2024, 2025)

# -- modelos
SEMILLA = 2016325
PROPORCION_PRUEBA = 0.20
PLIEGUES_CV = 5
META_WAPE = 15.0


def crear_carpetas() -> None:
    for carpeta in (DATOS, CACHE_PYSUS, SIH_FILTRADO, EXTERNOS, PROCESADOS,
                    MODELOS, TABLAS, FIGURAS):
        carpeta.mkdir(parents=True, exist_ok=True)


# -- códigos de DATASUS según microdatasus

# -- tablas del SIH-RD

ESPEC = {
    '1': 'Cirúrgico',
    '2': 'Obstétricos',
    '3': 'Clínicos',
    '4': 'Crônicos',
    '5': 'Psiquiatria',
    '6': 'Pneumologia sanitária (tsiologia)',
    '7': 'Pediátricos',
    '8': 'Reabilitação',
    '9': 'Leito Dia / Cirúrgicos',
    '10': 'Leito Dia / Aids',
    '11': 'Leito Dia / Fibrose Cística',
    '12': 'Leito Dia / Intercorrência Pós-Transplante',
    '13': 'Leito Dia / Geriatria',
    '14': 'Leito Dia / Saúde Mental',
    '51': 'UTI II Adulto COVID 19',
    '52': 'UTI II Pediátrica COVID 19',
    '64': 'Unidade Intermediária',
    '65': 'Unidade Intermediária Neonatal',
    '74': 'UTI I',
    '75': 'UTI Adulto II',
    '76': 'UTI Adulto III',
    '77': 'UTI Infantil I',
    '78': 'UTI Infantil II',
    '79': 'UTI Infantil III',
    '80': 'UTI Neonatal I',
    '81': 'UTI Neonatal II',
    '82': 'UTI Neonatal III',
    '83': 'UTI Queimados',
    '84': 'Acolhimento Noturno',
    '85': 'UTI Coronariana-UCO tipo II',
    '86': 'UTI Coronariana-UCO tipo III',
    '87': 'Saúde Mental (Clínico)',
    '88': 'Queimado Adulto (Clínico)',
    '89': 'Queimado Pediátrico (Clínico)',
    '90': 'Queimado Adulto (Cirúrgico)',
    '91': 'Queimado Pediátrico (Cirúrgico)',
    '92': 'UCI Unidade de Cuidados Intermediarios Neonatal Convencional',
    '93': 'UCI Unidade de Cuidados Intermediarios Neonatal Canguru',
    '94': 'UCI Unidade de Cuidados Intermediarios Pediatrico',
    '95': 'UCI Unidade de Cuidados Intermediarios Adulto',
    '96': 'Suporte Ventilatório Pulmonar COVID-19',
}

IDENT = {
    '1': 'Principal',
    '3': 'Continuação',
    '5': 'Longa permanência',
}

SEXO = {
    '1': 'Masculino',
    '2': 'Feminino',
    '3': 'Feminino',
}

MARCA_UTI = {
    '0': 'Não utilizou UTI',
    '51': 'UTI adulto - tipo II COVID 19',
    '52': 'UTI pediátrica - tipo II COVID 19',
    '74': 'UTI adulto - tipo I',
    '75': 'UTI adulto - tipo II',
    '76': 'UTI adulto - tipo III',
    '77': 'UTI infantil - tipo I',
    '78': 'UTI infantil - tipo II',
    '79': 'UTI infantil - tipo III',
    '80': 'UTI neonatal - tipo I',
    '81': 'UTI neonatal - tipo II',
    '82': 'UTI neonatal - tipo III',
    '83': 'UTI de queimados',
    '85': 'UTI coronariana tipo II - UCO tipo II',
    '86': 'UTI coronariana tipo III - UCO tipo III',
    '99': 'UTI Doador',
    '1': 'Utilizou mais de um tipo de UTI',
}

MARCA_UCI = {
    '0': 'Não utilizou UCI',
    '1': 'Unidade de cuidados intermed neonatal convencional',
    '2': 'Unidade de cuidados intermed neonatal canguru',
    '3': 'Unidade intermediária neonatal',
    '88': 'Utilizou dois tipos de leitos UCI',
}

COBRANCA = {
    '11': 'Alta curado',
    '12': 'Alta melhorado',
    '14': 'Alta a pedido',
    '15': 'Alta com previsão de retorno p/acomp do paciente',
    '16': 'Alta por evasão',
    '18': 'Alta por outros motivos',
    '19': 'Alta de paciente agudo em psiquiatria',
    '21': 'Permanência por características próprias da doença',
    '22': 'Permanência por intercorrência',
    '23': 'Permanência por impossibilidade sócio-familiar',
    '24': 'Permanência proc doação órg, tec, cél-doador vivo',
    '25': 'Permanência proc doação órg, tec, cél-doador morto',
    '26': 'Permanência por mudança de procedimento',
    '27': 'Permanência por reoperação',
    '28': 'Permanência por outros motivos',
    '29': 'Transferência para internação domiciliar',
    '32': 'Transferência para internação domiciliar',
    '31': 'Transferência para outro estabelecimento',
    '41': 'Óbito com DO fornecida pelo médico assistente',
    '42': 'Óbito com DO fornecida pelo IML',
    '43': 'Óbito com DO fornecida pelo SVO',
    '51': 'Encerramento administrativo',
    '61': 'Alta da mãe/puérpera e do recém-nascido',
    '17': 'Alta da mãe/puérpera e do recém-nascido',
    '62': 'Alta da mãe/puérpera e permanência recém-nascido',
    '13': 'Alta da mãe/puérpera e permanência recém-nascido',
    '63': 'Alta da mãe/puérpera e óbito do recém-nascido',
    '64': 'Alta da mãe/puérpera com óbito fetal',
    '65': 'Óbito da gestante e do concepto',
    '66': 'Óbito da mãe/puérpera e alta do recém-nascido',
    '67': 'Óbito da mãe/puérpera e permanência recém-nascido',
}

CAR_INT = {
    '1': 'Eletivo',
    '2': 'Urgência',
    '3': 'Acidente no local trabalho ou a serv da empresa',
    '4': 'Acidente no trajeto para o trabalho',
    '5': 'Outros tipo de acidente de trânsito',
    '6': 'Out tp lesões e envenen por agent quím físicos',
}

RACA_COR = {
    '1': 'Branca',
    '2': 'Preta',
    '3': 'Parda',
    '4': 'Amarela',
    '5': 'Indígena',
}

COMPLEX = {
    '1': 'Atenção Básica',
    '2': 'Média complexidade',
    '3': 'Alta complexidade',
}

FINANC = {
    '1': 'Atenção Básica (PAB)',
    '2': 'Assistência Farmacêutica',
    '4': 'Fundo de Ações Estratégicas e Compensações FAEC',
    '5': 'Incentivo - MAC',
    '6': 'Média e Alta Complexidade (MAC)',
    '7': 'Vigilância em Saúde',
}

FAEC_TP = {
    '10000': 'Atenção Básica (PAB)',
    '20000': 'Assistência Farmacêutica',
    '40001': 'Coleta de material',
    '40002': 'Diagnóstico em laboratório clínico',
    '40003': 'Coleta/exame anátomo-patológico colo uterino',
    '40004': 'Diagnóstico em neurologia',
    '40005': 'Diagnóstico em otorrinolaringologia/fonoaudiologia',
    '40006': 'Diagnóstico em psicologia/psiquiatria',
    '40007': 'Consultas médicas/outros profissionais de nível superior',
    '40008': 'Atenção domiciliar',
    '40009': 'Atendimento/acompanhamento em reabilitação física, mental, visual, auditiva e múltiplas defic',
    '40010': 'Atendimento/acompanhamento psicossocial',
    '40011': 'Atendimento/acompanhamento em saúde do idoso',
    '40012': 'Atendimento/acompanhamento de queimados',
    '40013': 'Atendimento/acompanhamento de diagnóstico de doenças endocrinas/metabólicas e nutricionais',
    '40014': 'Tratamento de doenças do sistema nervoso central e periférico',
    '40015': 'Tratamento de doenças do aparelho da visão',
    '40016': 'Tratamento em oncologia',
    '40017': 'Nefrologia',
    '40018': 'Tratamentos odontológicos',
    '40019': 'Cirurgia do sistema nervoso central e periférico',
    '40020': 'Cirurgias de ouvido, nariz e garganta',
    '40021': 'Deformidade labio-palatal e crânio-facial',
    '40022': 'Cirurgia do aparelho da visão',
    '40023': 'Cirurgia do aparelho circulatório',
    '40024': 'Cirurgia do aparelho digestivo, orgãos anexos e parede abdominal(inclui pré e pós operatório)',
    '40025': 'Cirurgia do aparelho geniturinário',
    '40026': 'Tratamento de queimados',
    '40027': 'Cirurgia reparadora para lipodistrofia',
    '40028': 'Outras cirurgias plásticas/reparadoras',
    '40029': 'Cirurgia orofacial',
    '40030': 'Sequenciais',
    '40031': 'Cirurgias em nefrologia',
    '40032': 'Transplantes de orgãos, tecidos e células',
    '40033': 'Medicamentos para transplante',
    '40034': 'OPM auditivas',
    '40035': 'OPM em odontologia',
    '40036': 'OPM em queimados',
    '40037': 'OPM em nefrologia',
    '40038': 'OPM para transplantes',
    '40039': 'Incentivos ao pré-natal e nascimento',
    '40040': 'Incentivo ao registro cívil de nascimento',
    '40041': 'Central Nacional de Regulação de Alta Complexidade (CNRAC)',
    '40042': 'Reguladores de Atividade hormonal - Inibidores de prolactina',
    '40043': 'Política Nacional de Cirurgias Eletivas',
    '40044': 'Redesignação e Acompanhamento',
    '40045': 'Projeto Olhar Brasil',
    '40046': 'Mamografia para Rastreamento',
    '40047': 'Projeto Olhar Brasil - Consulta',
    '40048': 'Projeto Olhar Brasil - Óculos',
    '40049': 'Implementar Cirg. CV Pediátrica',
    '40050': 'Cirurgias Eletivas - Componente I',
    '40051': 'Cirurgias Eletivas - Componente II',
    '40052': 'Cirurgias Eletivas - Componente III',
    '40053': 'Prótese Mamária - Exames',
    '40054': 'Prótese Mamária - Cirurgia',
    '40055': 'Transplante - Histocompatibilidade',
    '40056': 'Triagem Neonatal',
    '40057': 'Controle de qualidade do exame citopatológico do colo de útero',
    '40058': 'Exames do Leite Materno',
    '40059': 'Atenção as Pessoas em Situação de Violência Sexual',
    '40060': 'Sangue e Hemoderivados',
    '40061': 'Mamografia para rastreamento em faixa etária recomendada',
    '40062': 'Doenças Raras',
    '40063': 'Cadeiras de Rodas',
    '40064': 'Sistema de Frequencia Modulada Pessoal-FM',
    '40065': 'Medicamentos em Urgência',
    '40066': 'Cirurgias Eletivas - Componente Único',
    '40067': 'Atenção Especializada em Saúde Auditiva',
    '40068': 'Terapias Especializadas em Angiologia',
    '21012': 'FAEC CNRAC (21012-cód ant à tab unif-vál p/2008-01)',
    '21014': 'FAEC Eletiv(21014-cód ant à tab unif-vál p/2008-01)',
    '50000': 'Incentivo - MAC',
    '60000': 'Média e Alta Complexidade (MAC)',
    '70000': 'Vigilância em Saúde',
    '80000': 'Gestão do SUS',
    '40000': 'FAEC - Subtipo de financiamento ignorado',
    '40069': 'Tratamento de Doen\\u00e7a Macular',
    '40070': 'OPME N\\u00e3o Relacionados ao Ato Cir\\u00fargico',
    '40071': 'Diagn\\u00f3stico/tratamento em oncologia',
    '40072': 'Diagn\\u00f3stico de trombofilia em gestante',
    '40073': 'Reabilita\\u00e7\\u00e3o P\\u00f3s-COVID-19',
    '40074': 'Telemedicina em Urg\\u00eancia',
    '40075': 'Fisioterapia Cardiovascular',
    '40076': 'Hemodin\\u00e2mica em atendimento de urg\\u00eancia',
    '40077': 'Exames Sorol\\u00f3gicos e Imunol\\u00f3gicos',
}

GESTAO = {
    '0': 'Estadual',
    '2': 'Estadual plena',
    '1': 'Municipal plena assist',
}

REGCT = {
    '7100': 'TABELA DE NAO GERACAO DE CREDITO POR PRODUCAO NA INTERNACAO E/OU AMBULATORIO',
    '7101': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO NA MEDIA COMPLEXIDADE AMBULATORIAL',
    '7102': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO NA MEDIA COMPLEXIDADE HOSPITALAR',
    '7103': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO NA ALTA COMPLEXIDADE AMBULATORIAL',
    '7104': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO NA ALTA COMPLEXIDADE HOSPITALAR',
    '7105': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO PARA OS PROCEDIMENTOS FINANCIADOS COM O FAEC',
    '7106': 'ESTABELECIMENTO SEM GERAÇÃO DE CREDITO TOTAL - EXCLUINDO FAEC',
    '7107': 'ESTABELECIMENTO SEM GERACAO DE CREDITO NAS ACOES ESPEC. DE ODONTOLOGIA(INCENTIVO CEO I,II E III)',
    '7108': 'ESTABELECIMENTO SEM GERACAO DE CREDITO(INCENTIVO A SAUDE DO TRABALHADOR)',
    '7109': 'ESTABELECIMENTO SEM GERACAO DE CREDITO TOTAL-MEC',
    '7110': 'ESTABELECIMENTO DE SAUDE DA ESTRUTURA DO MINISTERIO DA SAUDE - SEM GERAÇAO DE CREDITO TOTAL',
    '7111': 'ESTABELECIMENTO DE SAUDE SEM GERACAO DE CREDITO - NASF, EXCETO FAEC',
    '7112': 'ESTABELECIMENTO SEM GERAÇÃO DE CREDITO TOTAL - INCLUINDO FAEC  - EXCLUSIVO PARA REDE SARAH',
    '7113': 'ESTABELECIMENTO SEM GERAÇÃO DE CREDITO TOTAL - INCLUINDO FAEC - OUTROS ESTABELECIMENTOS FEDERAIS',
    '7114': 'ESTABELECIMENTO DE SAÚDE SEM GERAÇÃO DE CRÉDITO TOTAL, INCLUSIVE FAEC - PRONTO ATENDIMENTO',
    '7115': 'ESTABELECIMENTO DE SAÚDE SEM GERAÇÃO DE CRÉDITO NA MÉDIA COMPLEXIDADE - HU/MEC',
    '7116': 'ESTABELECIMENTO DE SAÚDE SEM GERAÇÃO DE CRÉDITO NA MÉDIA COMPLEXIDADE - LRPD',
    '7117': 'Estabelecimento de Saúde sem geração de crédito na média complexidade (exceto OPM) - CER',
    '0': 'Sem regra contratual',
}

COD_IDADE = {
    '2': 'Dias',
    '3': 'Meses',
    '4': 'Anos',
    '5': 'Centena de anos (100 + idade)',
}

MORTE = {
    '0': 'Não',
    '1': 'Sim',
}

INFEHOSP = {
    '0': 'Não',
    '1': 'Sim',
}

IND_VDRL = {
    '0': 'Não',
    '1': 'Sim',
}

VINCPREV = {
    '1': 'Autônomo',
    '2': 'Desempregado',
    '3': 'Aposentado',
    '4': 'Não segurado',
    '5': 'Empregado',
    '6': 'Empregador',
}

INSTRU = {
    '1': 'Analfabeto',
    '2': '1º grau',
    '3': '2º grau',
    '4': '3º grau',
}

HOMONIMO = {
    '0': 'Não',
    '2': 'Sim',
}

NAT_JUR = {
    '1015': 'Órgão Público do Poder Executivo Federal',
    '1023': 'Órgão Público do Poder Exec Estadual ou Distr Fed',
    '1031': 'Órgão Público do Poder Executivo Municipal',
    '1040': 'Órgão Público do Poder Legislativo Federal',
    '1058': 'Órgão Público do Poder Legisl Estadual ou Dist Fed',
    '1066': 'Órgão Público do Poder Legislativo Municipal',
    '1074': 'Órgão Público do Poder Judiciário Federal',
    '1082': 'Órgão Público do Poder Judiciário Estadual',
    '1104': 'Autarquia Federal',
    '1112': 'Autarquia Estadual ou do Distrito Federal',
    '1120': 'Autarquia Municipal',
    '1139': 'Fundação Federal',
    '1147': 'Fundação Estadual ou do Distrito Federal',
    '1155': 'Fundação Municipal',
    '1163': 'Órgão Público Autônomo Federal',
    '1171': 'Órgão Público Autônomo Estadual ou Distr Federal',
    '1180': 'Órgão Público Autônomo Estadual ou Distr Federal',
    '1198': 'Comissão Polinacional',
    '1201': 'Fundo Público',
    '1210': 'Associação Pública',
    '2011': 'Empresa Pública',
    '2038': 'Sociedade de Economia Mista',
    '2046': 'Sociedade Anônima Aberta',
    '2054': 'Sociedade Anônima Fechada',
    '2062': 'Sociedade Empresária Limitada',
    '2070': 'Sociedade Empresária em Nome Coletivo',
    '2089': 'Sociedade Empresária em Comandita Simples',
    '2097': 'Sociedade Empresária em Comandita por Ações',
    '2127': 'Sociedade em Conta de Participação',
    '2135': 'Empresário (Individual)',
    '2143': 'Cooperativa',
    '2151': 'Consórcio de Sociedades',
    '2160': 'Grupo de Sociedades',
    '2178': 'Estabelecimento no Brasil de Sociedade Estrangeira',
    '2194': 'Estab no Brasil Empr Binacional Argentina-Brasil',
    '2216': 'Empresa Domiciliada no Exterior',
    '2224': 'Clube/Fundo de Investimento',
    '2232': 'Sociedade Simples Pura',
    '2240': 'Sociedade Simples Limitada',
    '2259': 'Sociedade Simples em Nome Coletivo',
    '2267': 'Sociedade Simples em Comandita Simples',
    '2275': 'Empresa Binacional',
    '2283': 'Consórcio de Empregadores',
    '2291': 'Consórcio Simples',
    '2305': 'Empr Individ Responsab Limitada (Natur Empresária)',
    '2313': 'Empr Individ Responsab Limitada (Natureza Simples)',
    '3034': 'Serviço Notarial e Registral (Cartório)',
    '3069': 'Fundação Privada',
    '3077': 'Serviço Social Autônomo',
    '3085': 'Condomínio Edilício',
    '3107': 'Comissão de Conciliação Prévia',
    '3115': 'Entidade de Mediação e Arbitragem',
    '3123': 'Partido Político',
    '3131': 'Entidade Sindical',
    '3204': 'Estab no Brasil de Fundação ou Associação Estrang',
    '3212': 'Fundação ou Associação Domiciliada no Exterior',
    '3220': 'Organização Religiosa',
    '3239': 'Comunidade Indígena',
    '3247': 'Fundo Privado',
    '3999': 'Associação Privada',
    '4014': 'Empresa Individual Imobiliária',
    '4022': 'Segurado Especial',
    '4081': 'Contribuinte Individual',
    '4090': 'Candidato a Cargo Político Eletivo',
    '4111': 'Leiloeiro',
    '5010': 'Organização Internacional',
    '5029': 'Representação Diplomática Estrangeira',
    '5037': 'Outras Instituições Extraterritoriais',
}

TP_UNID = {
    '1': 'Posto de sa\\u00fade',
    '2': 'Centro de sa\\u00fade / Unidade b\\u00e1sica',
    '4': 'Policl\\u00ednica',
    '5': 'Hospital geral',
    '7': 'Hospital Especializado',
    '9': 'Pronto socorro de hospital geral (antigo)',
    '12': 'Pronto socorro traumato-ortop\\u00e9dico (antigo)',
    '15': 'Unidade mista',
    '20': 'Pronto socorro geral',
    '21': 'Pronto socorro especializado',
    '22': 'Consult\\u00f3rio isolado',
    '32': 'Unidade m\\u00f3vel fluvial',
    '36': 'Cl\\u00ednica / Centro de sa\\u00fade de especialidade',
    '39': 'Unidade de apoio diagnose e terapia (SADT isolado)',
    '40': 'Unidade m\\u00f3vel terrestre',
    '42': 'Unidade m\\u00f3vel de n\\u00edvel pr\\u00e9-hospitalar na \\u00e1rea de urg\\u00eancia',
    '43': 'Farm\\u00e1cia',
    '45': 'Unidade de sa\\u00fade da fam\\u00edlia',
    '50': 'Unidade de vigil\\u00e2ncia em sa\\u00fade',
    '60': 'Cooperativa ou empresa de cess\\u00e3o de trabalhadores na sa\\u00fade',
    '61': 'Centro de parto normal - isolado',
    '62': 'Hospital / Dia - Isolado',
    '63': 'Unidade autorizadora',
    '64': 'Central de regula\\u00e7\\u00e3o de servi\\u00e7os de sa\\u00fade',
    '65': 'Unidade de vigil\\u00e2ncia epidemiol\\u00f3gica (antigo)',
    '66': 'Unidade de vigil\\u00e2ncia sanit\\u00e1ria (antigo)',
    '67': 'Laborat\\u00f3rio central de sa\\u00fade p\\u00fablica LACEN',
    '68': 'Central de gest\\u00e3o em sa\\u00fade',
    '69': 'Centro de aten\\u00e7\\u00e3o hemoterapia e/ou hematologica',
    '70': 'Centro de aten\\u00e7\\u00e3o psicosocial',
    '71': 'Centro de apoio a sa\\u00fade da fam\\u00edlia',
    '72': 'Unidade de aten\\u00e7\\u00e3o a sa\\u00fade ind\\u00edgena',
    '73': 'Pronto atendimento',
    '74': 'P\\u00f3lo academia da sa\\u00fade',
    '75': 'Telessa\\u00fade',
    '76': 'Central de regula\\u00e7\\u00e3o m\\u00e9dica das urg\\u00eancias',
    '77': 'Servi\\u00e7o de aten\\u00e7\\u00e3o domiciliar isolado (Home care)',
    '78': 'Unidade de aten\\u00e7\\u00e3o em regime residencial',
    '79': 'Oficina ortop\\u00e9dica',
    '80': 'Laborat\\u00f3rio de sa\\u00fade p\\u00fablica',
    '81': 'Central de regula\\u00e7\\u00e3o do acesso',
    '82': 'Central de notifica\\u00e7\\u00e3o, capta\\u00e7\\u00e3o e distribui\\u00e7\\u00e3o de \\u00f3rg\\u00e3os estadual',
    '83': 'P\\u00f3lo de preven\\u00e7\\u00e3o de doen\\u00e7as e agravos e promo\\u00e7\\u00e3o da sa\\u00fade',
    '84': 'Central de abastecimento',
    '85': 'Centro de imuniza\\u00e7\\u00e3o',
}

TPDISEC = {"0": "Sin diagnóstico secundario", "1": "Pré-existente", "2": "Adquirido"}

NAT_JUR.update({
    "1236": "Estado ou Distrito Federal",
    "1244": "Município",
    "1260": "Fundo Público da Administração Indireta Estadual ou do Distrito Federal",
    "1279": "Fundo Público da Administração Indireta Municipal",
})
FAEC_TP.update({
    "40080": "Subtipo 040080 (sin etiqueta; con complemento federal)",
    "40089": "Subtipo 040089 (sin etiqueta)",
})

TABLAS_SIH = {
    "ESPEC": ESPEC,
    "IDENT": IDENT,
    "SEXO": SEXO,
    "MARCA_UTI": MARCA_UTI,
    "MARCA_UCI": MARCA_UCI,
    "COBRANCA": COBRANCA,
    "CAR_INT": CAR_INT,
    "RACA_COR": RACA_COR,
    "COMPLEX": COMPLEX,
    "FINANC": FINANC,
    "FAEC_TP": FAEC_TP,
    "GESTAO": GESTAO,
    "REGCT": REGCT,
    "COD_IDADE": COD_IDADE,
    "MORTE": MORTE,
    "INFEHOSP": INFEHOSP,
    "IND_VDRL": IND_VDRL,
    "VINCPREV": VINCPREV,
    "INSTRU": INSTRU,
    "HOMONIMO": HOMONIMO,
    "NAT_JUR": NAT_JUR,
    "TPDISEC1": TPDISEC,
}

NAT_JUR_GRUPO = {
    "1": "Administración pública",
    "2": "Entidad empresarial",
    "3": "Entidad sin fines de lucro",
    "4": "Persona natural",
    "5": "Organización internacional",
}

TRADUCCIONES = {
    "sexo": {"Feminino": "Femenino", "Masculino": "Masculino"},
    "raza_cor": {"Branca": "Blanca", "Preta": "Negra", "Parda": "Parda", "Amarela": "Amarilla",
                 "Indígena": "Indígena"},
    "car_int": {"Eletivo": "Electiva", "Urgência": "Urgencia"},
    "espec": {"Cirúrgico": "Quirúrgica", "Clínicos": "Clínica", "Obstétricos": "Obstétrica",
              "Pediátricos": "Pediátrica", "Crônicos": "Crónicos", "Psiquiatria": "Psiquiatría",
              "Reabilitação": "Rehabilitación", "Leito Dia / Cirúrgicos": "Hospital de día quirúrgico"},
    "complex": {"Alta complexidade": "Alta complejidad", "Média complexidade": "Mediana complejidad",
                "Atenção Básica": "Atención básica"},
    "gestao": {"Estadual": "Estatal", "Estadual plena": "Estatal plena",
               "Municipal plena assist": "Municipal plena"},
}

UNIDADES_EDAD = {"Dias": "Días", "Meses": "Meses", "Anos": "Años",
                 "Centena de anos (100 + idade)": "Más de 100 años (100 + IDADE)"}

def grupo_cobranca(codigo: str | None) -> str | None:
    if codigo is None or pd.isna(codigo):
        return None
    try:
        n = int(codigo)
    except ValueError:
        return None
    if 11 <= n <= 19:
        return "Alta"
    if 21 <= n <= 28:
        return "Permanencia"
    if n in (29, 31, 32):
        return "Transferencia"
    if 41 <= n <= 43:
        return "Muerte"
    if n == 51:
        return "Cierre administrativo"
    if 61 <= n <= 67:
        return "Obstétrico"
    return "Otro"


# -- geografía con códigos IBGE

UF_POR_CODIGO = {
    "11": "RO", "12": "AC", "13": "AM", "14": "RR", "15": "PA", "16": "AP", "17": "TO",
    "21": "MA", "22": "PI", "23": "CE", "24": "RN", "25": "PB", "26": "PE", "27": "AL",
    "28": "SE", "29": "BA", "31": "MG", "32": "ES", "33": "RJ", "35": "SP", "41": "PR",
    "42": "SC", "43": "RS", "50": "MS", "51": "MT", "52": "GO", "53": "DF",
}

REGION_POR_DIGITO = {
    "1": "Norte", "2": "Nordeste", "3": "Sudeste", "4": "Sul", "5": "Centro-Oeste",
}

CAPITALES = {
    "110020", "120040", "130260", "140010", "150140", "160030", "172100",
    "211130", "221100", "230440", "240810", "250750", "261160", "270430",
    "280030", "292740", "310620", "320530", "330455", "355030", "410690",
    "420540", "431490", "500270", "510340", "520870", "530010",
}

# -- CID-10

CAPITULOS_CID = [
    ("A00", "B99", "I Infecciosas y parasitarias"),
    ("C00", "D48", "II Neoplasias"),
    ("D50", "D89", "III Sangre e inmunidad"),
    ("E00", "E90", "IV Endocrinas, nutricionales y metabólicas"),
    ("F00", "F99", "V Trastornos mentales"),
    ("G00", "G99", "VI Sistema nervioso"),
    ("H00", "H59", "VII Ojo"),
    ("H60", "H95", "VIII Oído"),
    ("I00", "I99", "IX Sistema circulatorio"),
    ("J00", "J99", "X Sistema respiratorio"),
    ("K00", "K93", "XI Sistema digestivo"),
    ("L00", "L99", "XII Piel"),
    ("M00", "M99", "XIII Osteomuscular"),
    ("N00", "N99", "XIV Genitourinario"),
    ("O00", "O99", "XV Embarazo y parto"),
    ("P00", "P96", "XVI Perinatal"),
    ("Q00", "Q99", "XVII Malformaciones congénitas"),
    ("R00", "R99", "XVIII Síntomas y hallazgos anormales"),
    ("S00", "T98", "XIX Lesiones y envenenamientos"),
    ("V01", "Y98", "XX Causas externas"),
    ("Z00", "Z99", "XXI Factores que influyen en la salud"),
    ("U00", "U99", "XXII Códigos especiales"),
]

SUBCATEGORIAS_E66 = {
    "E660": "E66.0 Obesidad debida a exceso de calorías",
    "E661": "E66.1 Obesidad inducida por drogas",
    "E662": "E66.2 Obesidad extrema con hipoventilación alveolar",
    "E668": "E66.8 Otras obesidades",
    "E669": "E66.9 Obesidad no especificada",
}

PROC_BARIATRICA = {"0407010386", "0407010173", "0407010360", "0407010181"}
PROC_MULTIPLES = {"0415010012", "0415020034", "0415020050"}


def grupo_procedimiento(codigo: str | None) -> str:
    if codigo is None or pd.isna(codigo):
        return "Sin información"
    c = str(codigo).strip()
    if c in PROC_BARIATRICA:
        return "Cirugía bariátrica"
    if c.startswith(("041304", "0415020018", "04100100")):
        return "Cirugía plástica reparadora"
    if c in PROC_MULTIPLES:
        return "Cirugías múltiples o secuenciales"
    if c.startswith("03"):
        return "Atención clínica o de urgencia"
    return "Otra cirugía"


COMORBILIDADES = {
    "diabetes": ("E10", "E11", "E12", "E13", "E14"),
    "hipertension": ("I10", "I11", "I12", "I13", "I15"),
    "apnea_sueno": ("G473",),
    "dislipidemia": ("E78",),
    "higado_graso": ("K760",),
}

# -- CNES camas de UCI

CODLEITO_UTI = {"51", "52", "74", "75", "76", "77", "78", "79", "80", "81", "82",
                "83", "85", "86"}
CODLEITO_UTI_ADULTO = {"51", "74", "75", "76", "85", "86"}


# -- funciones

def normalizar_codigo(serie: pd.Series) -> pd.Series:
    s = serie.astype("string").str.strip()
    s = s.mask(s.isin(["", "nan", "None", "<NA>"]))
    numerico = s.str.fullmatch(r"\d+(\.0+)?", na=False)
    s = s.where(~numerico, s.str.replace(r"\.0+$", "", regex=True).str.lstrip("0"))
    s = s.where(~(numerico & (s == "")), "0")
    return s


def decodificar(serie: pd.Series, tabla: dict) -> pd.Series:
    codigos = normalizar_codigo(serie)
    etiquetas = codigos.map(tabla)
    sin_etiqueta = etiquetas.isna() & codigos.notna()
    return etiquetas.where(~sin_etiqueta, "Código " + codigos.astype(str))


def limpiar_cid(serie: pd.Series) -> pd.Series:
    s = serie.astype("string").str.upper().str.replace(r"[^A-Z0-9]", "", regex=True)
    return s.mask(s.isin(["", "0000", "NAN"]))


def capitulo_cid(serie: pd.Series) -> pd.Series:
    cat = limpiar_cid(serie).str[:3]
    resultado = pd.Series(pd.NA, index=serie.index, dtype="string")
    for inicio, fin, nombre in CAPITULOS_CID:
        dentro = cat.notna() & (cat >= inicio) & (cat <= fin)
        resultado = resultado.mask(dentro, nombre)
    return resultado


def uf_de_municipio(serie: pd.Series) -> pd.Series:
    return serie.astype("string").str.strip().str[:2].map(UF_POR_CODIGO)


def region_de_municipio(serie: pd.Series) -> pd.Series:
    return serie.astype("string").str.strip().str[:1].map(REGION_POR_DIGITO)


def es_codigo_valido(serie: pd.Series, largo: int) -> pd.Series:
    return serie.astype("string").str.strip().str.fullmatch(rf"\d{{{largo}}}", na=False)

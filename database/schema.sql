CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Tabela de autenticacao (substitui credenciais fixas no gateway)
CREATE TABLE IF NOT EXISTS usuarios (
    id SERIAL PRIMARY KEY,
    usuario VARCHAR(50) UNIQUE NOT NULL,
    senha_hash VARCHAR(255) NOT NULL,
    role VARCHAR(30) NOT NULL DEFAULT 'tecnico',
    ativo BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS diagnosticos (
    id SERIAL PRIMARY KEY,
    cliente_nome character varying(100) NOT NULL,
    veiculo_id integer NOT NULL,
    peca_id integer NOT NULL,
    descricao_sintoma text NOT NULL,
    status character varying(30) DEFAULT 'ABERTO'::character varying,
    data_criacao timestamp without time zone DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS faturas (
    id SERIAL PRIMARY KEY,
    diagnostico_id integer NOT NULL,
    valor_peca numeric NOT NULL DEFAULT 0.00,
    valor_mao_de_obra numeric NOT NULL DEFAULT 120.00,
    valor_total numeric NOT NULL,
    status_pagamento character varying(30) NOT NULL DEFAULT 'PENDENTE'::character varying,
    forma_pagamento character varying(30) DEFAULT NULL::character varying,
    data_faturamento timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    desconto_aplicado numeric DEFAULT 0.00
);

CREATE TABLE IF NOT EXISTS pecas (
    id SERIAL PRIMARY KEY,
    nome character varying(100) NOT NULL,
    categoria character varying(50) NOT NULL,
    codigo_referencia character varying(50) NOT NULL,
    quantidade_estoque integer NOT NULL DEFAULT 5,
    preco numeric DEFAULT 150.00
);

CREATE TABLE IF NOT EXISTS veiculos (
    id SERIAL PRIMARY KEY,
    modelo character varying(100) NOT NULL,
    montadora character varying(50) NOT NULL,
    ano integer NOT NULL
);

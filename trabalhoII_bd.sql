DROP DATABASE IF EXISTS bolsa;

CREATE DATABASE bolsa;

\c bolsa;


-- Tabela de Usuários / Investidores
CREATE TABLE usuarios (
    id SERIAL PRIMARY KEY,
    nome VARCHAR(150) NOT NULL,
    email VARCHAR(150) UNIQUE NOT NULL,
    saldo DECIMAL(12, 2) NOT NULL DEFAULT 0.00
);

-- Tabela de Ativos (Ações e FIIs)
CREATE TABLE ativos (
    id SERIAL PRIMARY KEY,
    ticker VARCHAR(10) UNIQUE NOT NULL,
    tipo VARCHAR(10) CHECK (tipo IN ('ACAO', 'FII')) NOT NULL,
    nome_empresa VARCHAR(150) NOT NULL,
    preco_atual DECIMAL(10, 2) NOT NULL
);

-- Tabela de Portfólio / Carteira (Posição consolidada do usuário)
CREATE TABLE portfolio (
    id SERIAL PRIMARY KEY,
    usuario_id INT REFERENCES usuarios(id) ON DELETE CASCADE,
    ativo_id INT REFERENCES ativos(id) ON DELETE CASCADE,
    quantidade INT NOT NULL DEFAULT 0,
    preco_medio DECIMAL(10, 2) NOT NULL DEFAULT 0.00,
    CONSTRAINT uk_usuario_ativo UNIQUE (usuario_id, ativo_id)
);

-- Tabela de Transações (Histórico de compras e vendas)
CREATE TABLE transacoes (
    id SERIAL PRIMARY KEY,
    usuario_id INT REFERENCES usuarios(id) ON DELETE CASCADE,
    ativo_id INT REFERENCES ativos(id) ON DELETE CASCADE,
    tipo_transacao VARCHAR(10) CHECK (tipo_transacao IN ('COMPRA', 'VENDA')) NOT NULL,
    quantidade INT NOT NULL CHECK (quantidade > 0),
    preco_unitario DECIMAL(10, 2) NOT NULL,
    data_transacao TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Tabela de Auditoria (Registra alterações/operações para segurança)
CREATE TABLE auditoria_transacoes (
    id SERIAL PRIMARY KEY,
    transacao_id INT,
    usuario_id INT,
    detalhes TEXT,
    data_auditoria TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);


-- ==========================================================
-- 2. DADOS INICIAIS (Inserindo Ações e FIIs, Usuários)
-- ==========================================================

-- Inserindo Usuários de Teste
INSERT INTO usuarios (nome, email, saldo) VALUES 
('Carlos Silva', 'carlos@email.com', 15000.00),
('Ana Souza', 'ana@email.com', 25000.00);

-- Inserindo Ações e FIIs (Ações e Fundos Imobiliários)
INSERT INTO ativos (ticker, tipo, nome_empresa, preco_atual) VALUES 
('PETR4', 'ACAO', 'Petrobras PN', 38.50),
('VALE3', 'ACAO', 'Vale ON', 65.20),
('KNRI11', 'FII', 'Kinea Renda Imobiliária', 158.00),
('HGLG11', 'FII', 'CSHG Logística', 162.50);


-- ==========================================================
-- 3. FUNCTIONS (2 Funções Obrigatórias)
-- ==========================================================

-- Function 1: Calcula o patrimônio total do usuário (Saldo em conta + Valor de mercado dos ativos)
CREATE OR REPLACE FUNCTION fn_calcular_patrimonio(p_usuario_id INT)
RETURNS DECIMAL(12, 2) AS $$
DECLARE
    v_saldo_conta DECIMAL(12, 2);
    v_valor_ativos DECIMAL(12, 2);
BEGIN
    -- Busca o saldo em dinheiro do usuário
    SELECT saldo INTO v_saldo_conta 
    FROM usuarios 
    WHERE id = p_usuario_id;

    -- Calcula o valor total dos ativos na carteira baseando-se no preço atual
    SELECT COALESCE(SUM(p.quantidade * a.preco_atual), 0.00) INTO v_valor_ativos
    FROM portfolio p
    JOIN ativos a ON p.ativo_id = a.id
    WHERE p.usuario_id = p_usuario_id;

    RETURN v_saldo_conta + v_valor_ativos;
END;
$$ LANGUAGE plpgsql;

-- Function 2: Retorna o lucro/prejuízo estimado de um ativo na carteira do usuário
CREATE OR REPLACE FUNCTION fn_rentabilidade_ativo(p_usuario_id INT, p_ativo_id INT)
RETURNS DECIMAL(10, 2) AS $$
DECLARE
    v_qtd INT;
    v_pm DECIMAL(10, 2);
    v_preco_atual DECIMAL(10, 2);
BEGIN
    SELECT quantidade, preco_medio INTO v_qtd, v_pm
    FROM portfolio
    WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;

    IF NOT FOUND OR v_qtd = 0 THEN
        RETURN 0.00;
    END IF;

    SELECT preco_atual INTO v_preco_atual
    FROM ativos
    WHERE id = p_ativo_id;

    -- Retorna a variação percentual
    RETURN ((v_preco_atual - v_pm) / v_pm) * 100;
END;
$$ LANGUAGE plpgsql;


-- ==========================================================
-- 4. STORED PROCEDURES (2 Stored Procedures Obrigatórias)
-- ==========================================================

-- Stored Procedure 1: Realiza a compra de um ativo (atualiza saldo, transação e portfólio)
CREATE OR REPLACE PROCEDURE sp_comprar_ativo(
    IN p_usuario_id INT, 
    IN p_ativo_id INT, 
    IN p_quantidade INT
)
AS $$
DECLARE
    v_preco DECIMAL(10, 2);
    v_custo_total DECIMAL(12, 2);
    v_saldo_atual DECIMAL(12, 2);
    v_qtd_atual INT;
    v_pm_atual DECIMAL(10, 2);
    v_novo_pm DECIMAL(10, 2);
BEGIN
    -- Obter preço atual do ativo
    SELECT preco_atual INTO v_preco FROM ativos WHERE id = p_ativo_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ativo não encontrado.';
    END IF;

    v_custo_total := v_preco * p_quantidade;

    -- Verificar saldo do usuário
    SELECT saldo INTO v_saldo_atual FROM usuarios WHERE id = p_usuario_id;
    IF v_saldo_atual < v_custo_total THEN
        RAISE EXCEPTION 'Saldo insuficiente para realizar a compra.';
    END IF;

    -- Debitar saldo do usuário
    UPDATE usuarios SET saldo = saldo - v_custo_total WHERE id = p_usuario_id;

    -- Registrar a transação
    INSERT INTO transacoes (usuario_id, ativo_id, tipo_transacao, quantidade, preco_unitario)
    VALUES (p_usuario_id, p_ativo_id, 'COMPRA', p_quantidade, v_preco);

    -- Atualizar ou inserir no Portfólio (Preço Médio Ponderado)
    SELECT quantidade, preco_medio INTO v_qtd_atual, v_pm_atual 
    FROM portfolio WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;

    IF FOUND THEN
        v_novo_pm := ((v_qtd_atual * v_pm_atual) + v_custo_total) / (v_qtd_atual + p_quantidade);
        UPDATE portfolio 
        SET quantidade = quantidade + p_quantidade, preco_medio = v_novo_pm
        WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;
    ELSE
        INSERT INTO portfolio (usuario_id, ativo_id, quantidade, preco_medio)
        VALUES (p_usuario_id, p_ativo_id, p_quantidade, v_preco);
    END IF;
END;
$$ LANGUAGE plpgsql;

-- Stored Procedure 2: Realiza a venda de um ativo
CREATE OR REPLACE PROCEDURE sp_vender_ativo(
    IN p_usuario_id INT, 
    IN p_ativo_id INT, 
    IN p_quantidade INT
)
AS $$
DECLARE
    v_preco DECIMAL(10, 2);
    v_receita_total DECIMAL(12, 2);
    v_qtd_atual INT;
BEGIN
    -- Verificar se o usuário possui quantidade suficiente do ativo
    SELECT quantidade INTO v_qtd_atual 
    FROM portfolio 
    WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;

    IF NOT FOUND OR v_qtd_atual < p_quantidade THEN
        RAISE EXCEPTION 'Quantidade insuficiente na carteira para realizar a venda.';
    END IF;

    -- Obter preço atual do ativo
    SELECT preco_atual INTO v_preco FROM ativos WHERE id = p_ativo_id;
    v_receita_total := v_preco * p_quantidade;

    -- Creditar saldo ao usuário
    UPDATE usuarios SET saldo = saldo + v_receita_total WHERE id = p_usuario_id;

    -- Registrar a transação
    INSERT INTO transacoes (usuario_id, ativo_id, tipo_transacao, quantidade, preco_unitario)
    VALUES (p_usuario_id, p_ativo_id, 'VENDA', p_quantidade, v_preco);

    -- Atualizar portfólio
    IF v_qtd_atual = p_quantidade THEN
        DELETE FROM portfolio WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;
    ELSE
        UPDATE portfolio 
        SET quantidade = quantidade - p_quantidade 
        WHERE usuario_id = p_usuario_id AND ativo_id = p_ativo_id;
    END IF;
END;
$$ LANGUAGE plpgsql;


-- ==========================================================
-- 5. TRIGGERS (2 Triggers Obrigatórias)
-- ==========================================================

-- Trigger Function 1: Função auxiliar para a trigger de auditoria
CREATE OR REPLACE FUNCTION tg_fn_audita_transacao()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO auditoria_transacoes (transacao_id, usuario_id, detalhes)
    VALUES (
        NEW.id, 
        NEW.usuario_id, 
        CONCAT('Transação de ', NEW.tipo_transacao, ' registrada para o ativo ID: ', NEW.ativo_id, ' na quantidade de: ', NEW.quantidade)
    );
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Trigger 1: Disparada automaticamente APÓS inserir uma nova transação
CREATE TRIGGER trg_pos_transacao
AFTER INSERT ON transacoes
FOR EACH ROW
EXECUTE FUNCTION tg_fn_audita_transacao();


-- Trigger Function 2: Valida se o usuário tem saldo antes de prosseguir com uma compra direta (bloqueio preventivo)
CREATE OR REPLACE FUNCTION tg_fn_valida_saldo_compra()
RETURNS TRIGGER AS $$
DECLARE
    v_saldo DECIMAL(12, 2);
    v_preco DECIMAL(10, 2);
BEGIN
    IF NEW.tipo_transacao = 'COMPRA' THEN
        SELECT saldo INTO v_saldo FROM usuarios WHERE id = NEW.usuario_id;
        SELECT preco_atual INTO v_preco FROM ativos WHERE id = NEW.ativo_id;
        
        IF v_saldo < (v_preco * NEW.quantidade) THEN
            RAISE EXCEPTION 'Erro na Trigger: Saldo insuficiente para efetivar a transação.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Trigger 2: Disparada ANTES de inserir uma transação
CREATE TRIGGER trg_valida_compra_ativa
BEFORE INSERT ON transacoes
FOR EACH ROW
EXECUTE FUNCTION tg_fn_valida_saldo_compra();
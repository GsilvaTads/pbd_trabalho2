from flask import Flask, render_template, request, redirect, url_for, flash
import psycopg2
import psycopg2.extras

app = Flask(__name__)
app.secret_key = 'sua_chave_secreta_aqui'

# Configuração de Conexão com o PostgreSQL
def get_db_connection():
    conn = psycopg2.connect(
        host="localhost",
        database="bolsa",
        user="postgres",
        password="postgres"
    )
    return conn

# Rota Principal: Exibe o saldo do usuário, patrimônio total e a carteira de ativos
@app.route('/')
def index():
    conn = get_db_connection()
    cur = conn.cursor(cursor_factory=psycopg2.extras.DictCursor)
    
    # Selecionando o usuário padrão de ID 1 para demonstração
    usuario_id = 1
    
    # Busca dados do usuário
    cur.execute("SELECT * FROM usuarios WHERE id = %s;", (usuario_id,))
    usuario = cur.fetchone()
    
    # Chama a Function fn_calcular_patrimonio que criamos no SQL
    cur.execute("SELECT fn_calcular_patrimonio(%s);", (usuario_id,))
    patrimonio_total = cur.fetchone()[0]
    
    # Busca os ativos disponíveis para compra
    cur.execute("SELECT * FROM ativos;")
    ativos = cur.fetchall()
    
    # Busca a carteira (portfolio) do usuário
    cur.execute("""
        SELECT p.id, a.id as ativo_id, a.ticker, a.nome_empresa, a.tipo, p.quantidade, p.preco_medio, a.preco_atual,
               (p.quantidade * a.preco_atual) as valor_atual
        FROM portfolio p
        JOIN ativos a ON p.ativo_id = a.id
        WHERE p.usuario_id = %s;
    """, (usuario_id,))
    portfolio = cur.fetchall()
    
    cur.close()
    conn.close()
    
    return render_template('index.html', usuario=usuario, patrimonio=patrimonio_total, ativos=ativos, portfolio=portfolio)

# Rota para Executar a Compra (Utilizando a Stored Procedure sp_comprar_ativo)
@app.route('/comprar', methods=['POST'])
def comprar():
    usuario_id = 1
    ativo_id = int(request.form['ativo_id'])
    quantidade = int(request.form['quantidade'])
    
    conn = get_db_connection()
    cur = conn.cursor()
    
    try:
        # Chamando a Stored Procedure criada no PostgreSQL
        cur.execute("CALL sp_comprar_ativo(%s, %s, %s);", (usuario_id, ativo_id, quantidade))
        conn.commit()
        flash('Compra realizada com sucesso!', 'success')
    except Exception as e:
        conn.rollback()
        flash(f'Erro ao realizar compra: {e}', 'danger')
    finally:
        cur.close()
        conn.close()
        
    return redirect(url_for('index'))

# Rota para Executar a Venda (Utilizando a Stored Procedure sp_vender_ativo)
@app.route('/vender', methods=['POST'])
def vender():
    usuario_id = 1
    
    ativo_id_str = request.form.get('ativo_id')
    quantidade_str = request.form.get('quantidade')
    
    if not ativo_id_str or not quantidade_str:
        flash('Por favor, selecione um ativo e informe a quantidade para venda.', 'danger')
        return redirect(url_for('index'))
        
    ativo_id = int(ativo_id_str)
    quantidade = int(quantidade_str)
    
    conn = get_db_connection()
    cur = conn.cursor()
    
    try:
        cur.execute("CALL sp_vender_ativo(%s, %s, %s);", (usuario_id, ativo_id, quantidade))
        conn.commit()
        flash('Venda realizada com sucesso!', 'success')
    except Exception as e:
        conn.rollback()
        flash(f'Erro ao realizar venda: {e}', 'danger')
    finally:
        cur.close()
        conn.close()
        
    return redirect(url_for('index'))

if __name__ == '__main__':
    app.run(debug=True)
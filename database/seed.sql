INSERT INTO usuarios (usuario, senha_hash, role)
VALUES ('mecanico', crypt('123456', gen_salt('bf', 12)), 'tecnico')
ON CONFLICT (usuario) DO NOTHING;

INSERT INTO veiculos (id, modelo, montadora, ano) VALUES (1, 'Corolla 2.0', 'Toyota', 2023) ON CONFLICT DO NOTHING;
INSERT INTO veiculos (id, modelo, montadora, ano) VALUES (2, 'Civic Touring', 'Honda', 2022) ON CONFLICT DO NOTHING;
INSERT INTO veiculos (id, modelo, montadora, ano) VALUES (3, 'Compass Longitude', 'Jeep', 2024) ON CONFLICT DO NOTHING;
INSERT INTO pecas (id, nome, categoria, codigo_referencia, quantidade_estoque, preco) VALUES (1, 'Sensor de Temperatura', 'Injeção', 'ST-2001', 5, 150.00) ON CONFLICT DO NOTHING;
INSERT INTO pecas (id, nome, categoria, codigo_referencia, quantidade_estoque, preco) VALUES (2, 'Bomba de Combustível', 'Alimentação', 'BC-8890', 5, 150.00) ON CONFLICT DO NOTHING;
INSERT INTO pecas (id, nome, categoria, codigo_referencia, quantidade_estoque, preco) VALUES (3, 'Bobina de Ignição', 'Ignição', 'BI-5541', 9, 150.00) ON CONFLICT DO NOTHING;

backlink-manager-prod=> SELECT format(
    'INSERT INTO common_config (config_name, config_value, created_at) VALUES (%L, %L, %L);',
    config_name,
    config_value,
    NOW()
)
FROM common_config where config_name ~ 'api_url';

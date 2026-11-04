# 每台 IIS 使用。複製成 agent.psd1 後修改；agent.psd1 不進版控。
@{
    SharePath      = '\\certsrv\certflow'
    CertId         = 'example.com'        # 要跟中央 Export-Cert.ps1 的 -Id 一致
    Channel        = 'released'           # 金絲雀主機用 'released-canary'
    StoreName      = 'My'                 # 匯入到 LocalMachine\My
    # Sites         = @('Default Web Site') # 選用：只更換這些站台的綁定（不設就看所有 HTTPS 綁定）
    RemoveOldCerts = $false               # 選用：換完後清除不再使用的舊憑證
}

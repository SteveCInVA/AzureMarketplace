function Assert-NetworkingParameters {
    param(
        [bool]$EnablePrivateNetworking,
        [string]$VnetAddressPrefix = '10.0.0.0/22'
    )

    if (-not $EnablePrivateNetworking) { return }

    $message = 'vnetAddressPrefix must be a canonical, network-aligned RFC1918 IPv4 CIDR (/8 through /22), for example 10.0.0.0/22. Choose a range that does not overlap connected networks.'
    if ($VnetAddressPrefix -cnotmatch '^((?:0|[1-9][0-9]{0,2})\.){3}(?:0|[1-9][0-9]{0,2})/(?:[89]|1[0-9]|2[0-2])$') {
        throw $message
    }

    $address, $prefix = $VnetAddressPrefix.Split('/')
    $octets = @($address.Split('.') | ForEach-Object { [int]$_ })
    if (@($octets | Where-Object { $_ -gt 255 }).Count -gt 0) { throw $message }
    $number = [uint64]$octets[0] * 16777216 + [uint64]$octets[1] * 65536 + [uint64]$octets[2] * 256 + [uint64]$octets[3]
    $size = [uint64][math]::Pow(2, 32 - [int]$prefix)
    $private = ($octets[0] -eq 10 -and [int]$prefix -ge 8) -or
        ($octets[0] -eq 172 -and $octets[1] -ge 16 -and $octets[1] -le 31 -and [int]$prefix -ge 12) -or
        ($octets[0] -eq 192 -and $octets[1] -eq 168 -and [int]$prefix -ge 16)
    if (-not $private -or $number % $size -ne 0) { throw $message }
}

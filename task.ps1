$location = "DenmarkEast"
$resourceGroupName = "mate-azure-task-10"
$networkSecurityGroupName = "defaultnsg"
$virtualNetworkName = "vnet"
$subnetName = "default"
$sshKeyName = "linuxboxsshkey"
$sshKeyPublicKey = (Get-AzSshKey -ResourceGroupName $resourceGroupName -Name $sshKeyName -ErrorAction Stop).publicKey
$vmName = "matebox"
$vmSize = "Standard_B1s"
$availabilitySetName = "mateavalset"
$adminUsername = "azureuser"

Write-Host "Checking resource group..."
if (-not (Get-AzResourceGroup -Name $resourceGroupName -ErrorAction SilentlyContinue)) {
    New-AzResourceGroup -Name $resourceGroupName -Location $location -ErrorAction Stop
}

Write-Host "Checking NSG..."
$nsg = Get-AzNetworkSecurityGroup -Name $networkSecurityGroupName -ResourceGroupName $resourceGroupName -ErrorAction SilentlyContinue
if (-not $nsg) {
    $nsgRuleSSH = New-AzNetworkSecurityRuleConfig -Name SSH -Protocol Tcp -Direction Inbound -Priority 1001 -SourceAddressPrefix * -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 22 -Access Allow
    $nsgRuleHTTP = New-AzNetworkSecurityRuleConfig -Name HTTP -Protocol Tcp -Direction Inbound -Priority 1002 -SourceAddressPrefix * -SourcePortRange * -DestinationAddressPrefix * -DestinationPortRange 8080 -Access Allow
    $nsg = New-AzNetworkSecurityGroup -Name $networkSecurityGroupName -ResourceGroupName $resourceGroupName -Location $location -SecurityRules $nsgRuleSSH,$nsgRuleHTTP -ErrorAction Stop
}

Write-Host "Checking VNet..."
$vnet = Get-AzVirtualNetwork -Name $virtualNetworkName -ResourceGroupName $resourceGroupName -ErrorAction SilentlyContinue
if (-not $vnet) {
    $subnet = New-AzVirtualNetworkSubnetConfig -Name $subnetName -AddressPrefix "10.0.0.0/24"
    $vnet = New-AzVirtualNetwork -Name $virtualNetworkName -ResourceGroupName $resourceGroupName -Location $location -AddressPrefix "10.0.0.0/16" -Subnet $subnet -ErrorAction Stop
}

$subnet = $vnet.Subnets | Where-Object { $_.Name -eq $subnetName }
if (-not $subnet) { throw "Subnet default was not found in VNet vnet." }
Write-Host "Checking SSH key..."
if (-not (Get-AzSshKey -ResourceGroupName $resourceGroupName -Name $sshKeyName -ErrorAction SilentlyContinue)) {
    New-AzSshKey -Name $sshKeyName -ResourceGroupName $resourceGroupName -PublicKey $sshKeyPublicKey -ErrorAction Stop
}

Write-Host "Checking Availability Set..."
$availabilitySet = Get-AzAvailabilitySet -ResourceGroupName $resourceGroupName -Name $availabilitySetName -ErrorAction SilentlyContinue
if (-not $availabilitySet) {
    $availabilitySet = New-AzAvailabilitySet -ResourceGroupName $resourceGroupName -Name $availabilitySetName -Location $location -PlatformFaultDomainCount 2 -PlatformUpdateDomainCount 5 -Sku Aligned -ErrorAction Stop
}

$temporaryPassword = ConvertTo-SecureString "$([guid]::NewGuid().ToString())Aa1!" -AsPlainText -Force
$credential = [System.Management.Automation.PSCredential]::new($adminUsername, $temporaryPassword)

for ($i = 1; $i -le 2; $i++) {
    $currentVmName = "$vmName-$i"
    $existingVm = Get-AzVM -ResourceGroupName $resourceGroupName -Name $currentVmName -ErrorAction SilentlyContinue

    if ($existingVm) {
        if ($existingVm.AvailabilitySetReference.Id -ne $availabilitySet.Id) {
            throw "$currentVmName exists but is not assigned to the required Availability Set."
        }
        Write-Host "$currentVmName already exists in the Availability Set. Skipping."
        continue
    }

    Write-Host "Creating $currentVmName..."

    $nicName = "$currentVmName-nic"
    $nic = Get-AzNetworkInterface -Name $nicName -ResourceGroupName $resourceGroupName -ErrorAction SilentlyContinue
    if (-not $nic) {
        $nic = New-AzNetworkInterface -Name $nicName -ResourceGroupName $resourceGroupName -Location $location -Subnet $subnet -NetworkSecurityGroup $nsg -ErrorAction Stop
    }

    $vmConfig = New-AzVMConfig -VMName $currentVmName -VMSize $vmSize -AvailabilitySetId $availabilitySet.Id
    $vmConfig = Set-AzVMOperatingSystem -VM $vmConfig -Linux -ComputerName $currentVmName -Credential $credential -DisablePasswordAuthentication
    $vmConfig = Add-AzVMSshPublicKey -VM $vmConfig -KeyData $sshKeyPublicKey -Path "/home/$adminUsername/.ssh/authorized_keys"
    $vmConfig = Set-AzVMSourceImage -VM $vmConfig -PublisherName "Canonical" -Offer "0001-com-ubuntu-server-jammy" -Skus "22_04-lts-gen2" -Version "latest"
    $vmConfig = Add-AzVMNetworkInterface -VM $vmConfig -Id $nic.Id -Primary

    New-AzVM -ResourceGroupName $resourceGroupName -Location $location -VM $vmConfig -ErrorAction Stop
}

Write-Host "Both VMs are deployed in the Availability Set."





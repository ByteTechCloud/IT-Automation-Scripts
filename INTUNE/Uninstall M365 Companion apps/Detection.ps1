$App = Get-AppxPackage -AllUsers | Where-Object {

$_.PackageFamilyName -eq "Microsoft.M365Companions_8wekyb3d8bbwe"

}


if ($App) {

Write-Output "Installed"

exit 1

}

else {

exit 0

}

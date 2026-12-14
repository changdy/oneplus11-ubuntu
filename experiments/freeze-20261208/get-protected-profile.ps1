param([switch]$IccErrors,[switch]$PanelReadback,[switch]$PanelFhd)
$folder=if ($PanelFhd) { 'panel-fhd-20261208' } elseif ($PanelReadback) { 'panel-id-20261208' } elseif ($IccErrors) { 'mdss-probe-20261208' } else { 'trial-reset-8min-20261208' }
Import-PowerShellDataFile (Join-Path $PSScriptRoot "../$folder/field-profile.psd1")

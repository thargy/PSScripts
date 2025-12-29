<#
.SYNOPSIS
    Downloads all historical versions of a SharePoint/OneDrive file using a browser session cookie.

.DESCRIPTION
    This function bypasses App Registration requirements by using a captured browser cookie.
    It downloads the current and all previous versions, creating a timestamped backup of the file history.
    It also updates the local file attributes (Created/Modified) to match the history.

.PARAMETER SiteUrl
    The base URL of the OneDrive/SharePoint site.
    e.g. "https://mycustomdomain.sharepoint.com/personal/myname_domain_com"

.PARAMETER FileId
    The GUID of the file (sourcedoc). You can find this in the URL when viewing the file in the browser.
    e.g. "bfe6b020-8d0b-4a29-a1d4-4633ef9fdd3b"

.PARAMETER Cookie
    The full 'Cookie' string from an authenticated browser session.
    
    HOW TO GET THE COOKIE:
    1. Open Chrome/Edge and log into OneDrive.
    2. Press F12 to open Developer Tools -> Go to the 'Network' tab.
    3. Select Disable Cache from DevTools.
    4. Refresh the page.
    5. Search for "FedAuth"
    6. Look for cookies in the results.
    6. Look for Cookie in the Headers tab.
    7. Paste the value into the $Cookie parameter.

.PARAMETER DestinationPath
    The local folder where versions will be saved.
#>
function Get-SPFileVersions {
    param (
        [Parameter(Mandatory = $true)]
        [string]$SiteUrl,

        [Parameter(Mandatory = $true)]
        [string]$FileId,

        [Parameter(Mandatory = $true)]
        [string]$Cookie,

        [string]$DestinationPath = "D:\OneDrive_Versions"
    )

    # 1. Setup Headers
    $ApiHeaders = @{ "Cookie" = $Cookie; "Accept" = "application/json;odata=verbose" }
    $DownloadHeaders = @{ "Cookie" = $Cookie }
    
    # 2. Culture Fix (Force US date parsing for SharePoint API)
    $USCulture = [System.Globalization.CultureInfo]::GetCultureInfo("en-US")

    # 3. Get File Metadata
    Write-Host "Connecting to file ($FileId)..." -NoNewline
    try {
        $MetaUrl = "$SiteUrl/_api/web/GetFileById('$FileId')"
        $MetaResponse = Invoke-RestMethod -Uri $MetaUrl -Headers $ApiHeaders -Method Get
        $FileMetadata = $MetaResponse.d
        Write-Host " Found: $($FileMetadata.Name)" -ForegroundColor Green
    }
    catch {
        Write-Error "`nFailed. Cookie might be expired or ID is wrong."
        return
    }

    # 4. Create Output Directory
    $SaveDir = Join-Path $DestinationPath $FileMetadata.Name
    if (!(Test-Path $SaveDir)) { New-Item -Path $SaveDir -ItemType Directory | Out-Null }

    # 5. Download Current Version
    $CurrentDate = [DateTime]::Parse($FileMetadata.TimeLastModified, $USCulture)
    $CurrentName = "{0:yyyy-MM-dd_HHmm}_v{1}_{2}" -f $CurrentDate, $FileMetadata.UIVersionLabel, $FileMetadata.Name
    $CurrentPath = Join-Path $SaveDir $CurrentName
    
    Write-Host "Downloading Current ($CurrentName)..." -NoNewline
    try {
        $CurrentUrl = "$SiteUrl/_api/web/GetFileById('$FileId')/OpenBinaryStream"
        Invoke-WebRequest -Uri $CurrentUrl -Headers $DownloadHeaders -OutFile $CurrentPath
        
        # TIMESTAMP FIX
        $FileItem = Get-Item $CurrentPath
        $FileItem.CreationTime = $CurrentDate
        $FileItem.LastWriteTime = $CurrentDate
        
        Write-Host "Done" -ForegroundColor Green
    }
    catch { Write-Host "Failed: $_" -ForegroundColor Red }

    # 6. Fetch History List
    $VersionsUrl = "$SiteUrl/_api/web/GetFileById('$FileId')/Versions"
    $Versions = (Invoke-RestMethod -Uri $VersionsUrl -Headers $ApiHeaders -Method Get).d.results
    Write-Host "Found $($Versions.Count) historical versions." -ForegroundColor Cyan

    # 7. Download History Loop
    foreach ($Ver in $Versions) {
        # Parse Date
        try {
            $Date = [DateTime]::Parse($Ver.Created, $USCulture)
            $TimeStamp = $Date.ToString("yyyy-MM-dd_HHmm")
        }
        catch { 
            $Date = Get-Date # Fallback
            $TimeStamp = "UnknownDate" 
        }

        # Construct Filename
        $SaveName = "${TimeStamp}_v$($Ver.VersionLabel)_$($FileMetadata.Name)"
        $SavePath = Join-Path $SaveDir $SaveName
        
        # Construct Direct URL (_vti_history)
        $RelUrl = $Ver.Url.TrimStart('/')
        $EscapedRelUrl = [Uri]::EscapeUriString($RelUrl)
        $VerDownloadUrl = "$SiteUrl/$EscapedRelUrl"

        Write-Host "Downloading $SaveName..." -NoNewline
        try {
            Invoke-WebRequest -Uri $VerDownloadUrl -Headers $DownloadHeaders -OutFile $SavePath
            
            # TIMESTAMP FIX (Set local file attributes to match SharePoint history)
            $FileItem = Get-Item $SavePath
            $FileItem.CreationTime = $Date
            $FileItem.LastWriteTime = $Date

            Write-Host "Done" -ForegroundColor Green
        }
        catch {
            Write-Host "Failed" -ForegroundColor Red
            Write-Host "DEBUG URL: $VerDownloadUrl" -ForegroundColor Gray
        }
    }
}

# --- EXAMPLE USAGE ---
# Copy your cookie below, remove comments and run:
#$MyCookie = "SIMI=..."

#$MyUrl = "https://???.sharepoint.com/personal/???"
#$MyId = "???"
#Get-SPFileVersions -SiteUrl $MyUrl -FileId $MyId -Cookie $MyCookie

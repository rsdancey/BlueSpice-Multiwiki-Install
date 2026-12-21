<?php
# ============================================
# BlueSpice Wiki Post-Init Settings Template
# ============================================
# This template should be copied to /bluespice/<wiki-name>/post-init-settings.php
# when creating a new wiki instance.
#
# Auth extensions are loaded only when their extension.json exists.
# This safely handles task containers that lack the extensions, and also
# allows update.php to see the schema so DB tables are created automatically.

# Set a useable /tmp directory
# $GLOBALS['mwsgRunJobsTriggerRunnerWorkingDir'] = '/tmp/wiki';

# ============================================
# Debug Logging (opt-in via env var)
# ============================================
# Set DEV_WIKI_DEBUG_LOGFILE=/data/bluespice/logs/mw-debug.log in the container
# environment to enable MediaWiki debug logging. Do NOT enable in production.
if ( getenv( 'DEV_WIKI_DEBUG_LOGFILE' ) ) {
    $wgDebugLogFile = getenv( 'DEV_WIKI_DEBUG_LOGFILE' );
}

# Override the default with a bundle of filetypes:
$wgFileExtensions = array('png', 'gif', 'jpg', 'jpeg', 'ppt', 'pdf', 
'psd', 'mp3', 'xls', 'xlsx', 'doc','docx', 'mp4', 'mov', 'ico' );

$wgCookieExpiration = 86400;
$wgExtendedLoginCookieExpiration = null;

# May lock session value for 8 hours we'll see                                                                                        
$wgObjectCacheSessionExpiry = 28800;     

# sets a tmp directory other than the default                                                                                         
$wgTmpDirectory = "/tmp/wiki";     

# BlueSpice Permission Manager Presets
$GLOBALS['bsgOverridePermissionManagerAllowedPresets'] = [ 'public', 'protected', 'private', 'custom' ];


# ============================================
# Parser Cache
# ============================================
# The bluespice/wiki container sets wgParserCacheType = CACHE_NONE by default,
# forcing a full wikitext re-parse on every page view and post-save page load.
# With memcached already configured as the main cache backend, enabling the
# parser cache here significantly reduces page load times (especially for
# large pages) at no extra cost.
$GLOBALS['wgParserCacheType'] = CACHE_MEMCACHED;

# ============================================
# On-demand thumbnail generation (private wiki)
# ============================================
# These wikis are private: uploads are served through img_auth.php. img_auth.php
# only streams thumbnails that already exist on disk and returns HTTP 403 for any
# that don't, which shows up as broken images in UIs that request a thumbnail URL
# directly without first generating it (the FlexiSkin logo configurator and the
# File "Preview" tab). Routing thumbnail URLs through thumb.php makes MediaWiki
# generate them on demand, while thumb.php still enforces the wiki read permission
# (anonymous requests for private images are denied). Full-size originals continue
# to be served through img_auth.php.
$GLOBALS['wgThumbnailScriptPath'] = $GLOBALS['wgScriptPath'] . '/thumb.php';

# BlueSpice Extended Search Backend Configuration
$GLOBALS["bsgESBackendHost"] = "bluespice-search";                                                                                    
$GLOBALS["bsgESBackendPort"] = "9200";                                                                                                
$GLOBALS["bsgESBackendTransport"] = "http";                                                                                           
$GLOBALS["bsgESBackendUsername"] = "";                                                                                                
$GLOBALS["bsgESBackendPassword"] = "";  

# Whitelist some pages                                                                                                                
$wgWhitelistRead = [                                                                                                                  
    'Privacy Policy',                                                                                                                 
    'Special:Login',                                                                                                                  
    'Special:CreateAccount',                                                                                                          
    'Special:CreateAccount/return'                                                                                                    
];   

# add a function to autoadd new users to basic groups                                                                                 
# NOTE: Comment this out if you want the public to read and not edit
    $wgHooks['LocalUserCreated'][] = function ( User $user, $autocreated ) {
    $services = MediaWiki\MediaWikiServices::getInstance();
    $userGroupManager = $services->getUserGroupManager();
    $userGroupManager->addUserToGroup( $user, 'editor' );
    $userGroupManager->addUserToGroup( $user, 'reviewer' );
};       

# Let logged-in users send email (Special:EmailUser). BlueSpice assigns rights
# by role and ignores $wgGroupPermissions for them; by default only the
# maintenanceadmin role carries sendemail. Add it to the reader role, which the
# user and sysop groups have.
$GLOBALS['bsgPermissionConfig']['sendemail'] = [ 'type' => 'global', 'roles' => [ 'reader', 'maintenanceadmin' ] ];

# Post-initialization settings
# Additional configurations will be appended below

# ============================================
# SMTP Email Configuration
# ============================================

# Email configuration
$wgPasswordSender = '{{SMTP_USER}}';
$wgEmergencyContact = '{{SMTP_USER}}';
$wgNoReplyAddress = '{{SMTP_USER}}';

# SMTP configuration
$wgSMTP = [
    'host'     => '{{SMTP_HOST}}',
    'IDHost'   => '{{WIKI_HOST}}',
    'port'     => {{SMTP_PORT}},
    'auth'     => true,
    'username' => '{{SMTP_USER}}',
    'password' => '{{SMTP_PASS}}'
];

# ============================================
# GTag Extension (Google Analytics)
# ============================================
$gtagPath = '/app/bluespice/w/extensions/GTag';
$gtagAnalyticsId = '{{GTAG_ANALYTICS_ID}}';
if ( file_exists( $gtagPath . '/extension.json' ) && $gtagAnalyticsId !== '' ) {
    wfLoadExtension( 'GTag' );
    $wgGTagAnalyticsId = $gtagAnalyticsId;
    $wgCSPHeader['script-src'][] = '*.googletagmanager.com';
}


# ============================================
# OAuth Extensions Loading
# ============================================
# file_exists() checks safely handle missing extensions without false-positives
# and allow update.php to create required DB tables during initialization.

$pluggableAuthPath = '/app/bluespice/w/extensions/PluggableAuth';
$openIDConnectPath = '/app/bluespice/w/extensions/OpenIDConnect';

if ( file_exists( $pluggableAuthPath . '/extension.json' ) ) {
    wfLoadExtension( 'PluggableAuth' );
}

if ( file_exists( $openIDConnectPath . '/extension.json' ) ) {
    wfLoadExtension( 'OpenIDConnect' );
}

# ============================================
# SemanticMediaWiki + SemanticExtraSpecialProperties
# ============================================
# file_exists() guards allow update.php to create DB tables safely and
# handle containers where the extensions have not been installed.
$smwPath  = '/app/bluespice/w/extensions/SemanticMediaWiki';
$sespPath = '/app/bluespice/w/extensions/SemanticExtraSpecialProperties';

if ( file_exists( $smwPath . '/extension.json' ) ) {
    wfLoadExtension( 'SemanticMediaWiki' );
}

if ( file_exists( $sespPath . '/extension.json' ) ) {
    wfLoadExtension( 'SemanticExtraSpecialProperties' );
    // Enable edit-count, revision-count, and modification-date tracking for #ask queries.
    $sespgEnabledPropertyList = [ '_USEREDITCNT', '_NREV', '_MODT' ];
}

# ============================================
# Google OAuth Configuration
# ============================================
# Provider credentials are configured via BlueSpice ConfigManager UI
# (stored in bs_settings3 DB table as DistributionConnectorPluggableAuthConfig).
# Do not set $wgPluggableAuth_Config here - it conflicts with the DB config.

if ( file_exists( $pluggableAuthPath . '/extension.json' ) ) {
    # Enable local login alongside SSO so admins can always log in
    $wgPluggableAuth_EnableLocalLogin = true;
    $wgPluggableAuth_EnableAutoLogin = false;

    # autocreateaccount=false: SSO logins are only permitted for existing accounts (created by admin)
    $wgGroupPermissions['*']['autocreateaccount'] = false;
    # Prevent manual self-registration via Special:CreateAccount
    $wgGroupPermissions['*']['createaccount'] = false;

    $wgPluggableAuth_EnableLocalProperties = true;
    $wgPluggableAuth_EnableLocalUsers = true;

    # Match SSO logins to existing accounts by email address
    $wgOpenIDConnect_MigrateUsersByEmail = true;
    $wgOpenIDConnect_UseEmailNameAsUserName = false;
    $wgOpenIDConnect_UseRealNameAsUserName = false;
    $wgOpenIDConnect_ForceLogout = false;
}


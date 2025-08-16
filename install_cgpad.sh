#!/bin/bash
# CoinGatePad / Memex Auto Installer for Ubuntu 22.04 LTS
# AWS Free Tier Safe Setup

DOMAIN="coingatepad.com"
DB_NAME="cgpad_db"
DB_USER="cgpad_user"
DB_PASS="$(openssl rand -base64 16)" # auto-generate strong password
ADMIN_WALLET="0x4e4e08eAEDbc78A74aCeA369D7687d95EacB773a"

echo "=== Updating system and installing base packages ==="
sudo apt update && sudo apt -y upgrade
sudo apt -y install unzip git curl software-properties-common ufw

echo "=== Setting timezone ==="
sudo timedatectl set-timezone Africa/Lagos

echo "=== Adding 2GB swap (for npm builds) ==="
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
sudo swapon -a

echo "=== Installing Apache, MySQL, PHP 8.2 ==="
sudo apt -y install apache2 mysql-server
sudo add-apt-repository -y ppa:ondrej/php
sudo apt update
sudo apt -y install libapache2-mod-php8.2 php8.2 php8.2-{cli,common,mbstring,xml,zip,curl,gd,imagick,mysql,sqlite3,bcmath,intl}
sudo a2enmod rewrite headers ssl

echo "=== Securing MySQL ==="
sudo mysql -e "CREATE DATABASE ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
sudo mysql -e "CREATE USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
sudo mysql -e "GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';"
sudo mysql -e "FLUSH PRIVILEGES;"

echo "=== Installing Composer and Node.js 20 ==="
php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"
php composer-setup.php --install-dir=/usr/local/bin --filename=composer
rm composer-setup.php
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt -y install nodejs

echo "=== Setting up Apache Virtual Host for ${DOMAIN} ==="
sudo mkdir -p /var/www/${DOMAIN}
sudo chown -R www-data:www-data /var/www/${DOMAIN}
sudo chmod -R 775 /var/www/${DOMAIN}

cat <<EOF | sudo tee /etc/apache2/sites-available/${DOMAIN}.conf
<VirtualHost *:80>
    ServerName ${DOMAIN}
    ServerAlias www.${DOMAIN}
    DocumentRoot /var/www/${DOMAIN}/public

    <Directory /var/www/${DOMAIN}/public>
        AllowOverride All
        Require all granted
        Options FollowSymLinks
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/${DOMAIN}-error.log
    CustomLog \${APACHE_LOG_DIR}/${DOMAIN}-access.log combined
</VirtualHost>
EOF

sudo a2dissite 000-default.conf
sudo a2ensite ${DOMAIN}.conf
sudo systemctl reload apache2

echo "=== Cloning Memex repo ==="
cd /var/www
sudo git clone https://github.com/scriptoshi/memex.git ${DOMAIN}
sudo chown -R www-data:www-data /var/www/${DOMAIN}
cd /var/www/${DOMAIN}

echo "=== Installing PHP dependencies ==="
sudo -u www-data composer install --no-dev --prefer-dist --optimize-autoloader

echo "=== Setting up .env file ==="
sudo -u www-data cp .env.example .env
sudo -u www-data sed -i "s/DB_DATABASE=.*/DB_DATABASE=${DB_NAME}/" .env
sudo -u www-data sed -i "s/DB_USERNAME=.*/DB_USERNAME=${DB_USER}/" .env
sudo -u www-data sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=${DB_PASS}/" .env
sudo -u www-data sed -i "s|APP_URL=.*|APP_URL=https://${DOMAIN}|" .env
sudo -u www-data sed -i "s/ADMIN=.*/ADMIN=${ADMIN_WALLET}/" .env
sudo -u www-data sed -i "s/REVERB_HOST=.*/REVERB_HOST=${DOMAIN}/" .env

echo "=== Generating Laravel key & migrating database ==="
sudo -u www-data php artisan key:generate
sudo -u www-data php artisan migrate --seed

echo "=== Building frontend assets ==="
sudo -u www-data npm install
sudo -u www-data npm run production

echo "=== Setting permissions ==="
sudo mkdir -p storage/app/public/uploads/
sudo -u www-data php artisan storage:link
sudo chgrp -R www-data storage bootstrap/cache
sudo chmod -R ug+rwx storage bootstrap/cache

echo "=== Installing Certbot SSL ==="
sudo apt -y install certbot python3-certbot-apache
sudo certbot --apache -d ${DOMAIN} -d www.${DOMAIN} --non-interactive --agree-tos -m admin@${DOMAIN}

echo "=== Setting up cron for Laravel scheduler ==="
echo "* * * * * www-data cd /var/www/${DOMAIN} && php artisan schedule:run >> /dev/null 2>&1" | sudo tee /etc/cron.d/laravel-scheduler
sudo chmod 644 /etc/cron.d/laravel-scheduler

echo "=== Installing Supervisor for queues & Reverb ==="
sudo apt -y install supervisor
cd /var/www/${DOMAIN}
sudo chmod +x laravel-reverb-setup.sh queue-worker-setup.sh
sudo bash ./laravel-reverb-setup.sh
sudo bash ./queue-worker-setup.sh

echo "=== Enabling firewall (UFW) ==="
sudo ufw allow OpenSSH
sudo ufw allow "Apache Full"
sudo ufw --force enable

echo "=== Done! ==="
echo "MySQL User: ${DB_USER}"
echo "MySQL Pass: ${DB_PASS}"
echo "Site: https://${DOMAIN}"

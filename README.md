# Tailarr

Self-hosted media stack on your own tailnet. One command installs a controller that
deploys and wires the services for you, reachable privately over Tailscale.

## What you need

- A computer or a rented server that is always on, with Ubuntu 24.04 or Debian 13. 4 GB of memory is
  enough for Tailarr with Jellyfin, Sonarr and Radarr.
- An account at [Tailscale](https://tailscale.com). The free one will do.
- Tailscale on each device that should open your apps, also on the one with your browser.
- Only for downloads: an account at a Usenet provider and one at an indexer. For movies that you
  have already, you need neither.

## Install

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/install.sh)"
```

macOS:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/install-mac.sh)"
```

The installer needs a Tailscale OAuth client. On Linux it leads you through the steps below.
On a Mac, do them first. On both, it shows what it adds to your Tailscale rules, and asks before
it does. Without a terminal nobody can be asked, and it adds the lines.

## After the installation

1. Open the address that the installer shows, on a device with Tailscale. Choose "Or paste the admin
   token", and paste the token that it shows below the address.
2. On the page Storage, add a library. For movies that are on this computer already, that's the folder
   that they are in.
3. In the Catalog, install Jellyfin. On the page People, choose yourself, then Jellyfin, and set a
   password. Now you can sign in to Jellyfin and watch.

Sonarr and Radarr put new shows and movies into `media/tv` and `media/movies` in your library. If it
has the folders `tv` and `movies` instead, they use those. Jellyfin finds them in both places.

A new version of Tailarr is on the page Settings, with a button to install it.

## Tailscale

Tailarr puts your apps on a tailnet. That's a private Tailscale network that your devices are in,
so they reach your apps from anywhere. There are two ways, and both work equally well:

- **Use the tailnet you have.** Your devices are in it already, and your rules stay as they are.
  Tailarr adds its own part, and shows it before it does.
- **Make a new one just for Tailarr.** It's free, and nothing else is in it. Each device that
  should reach your apps signs in there. A device uses one tailnet at a time.

### 1. The rules

Open [Access controls](https://console.tailscale.com/admin/acls) and choose **JSON editor**.

**The tailnet you have:** if `tag:tailarr-ctrl` isn't in there yet, add these lines right below the
first `{` in the file. If there is a `"tagOwners": {` already, without `//` in front of it, add only
the four lines in the middle, right below it.

```jsonc
"tagOwners": {
    // >>> tailarr-managed:tagowners
    "tag:tailarr-ctrl": ["autogroup:admin", "tag:tailarr-ctrl"],
    "tag:tailarr": ["autogroup:admin", "tag:tailarr-ctrl"],
    // <<< tailarr-managed:tagowners
},
```

Leave everything else as it is, and save. They are only names for Tailarr's own devices. They don't
let anyone connect to anything. Two Tailarr servers in one tailnet don't work yet.

**A new tailnet:** [sign up](https://login.tailscale.com/start) with an account that you don't use
for Tailscale yet. Check at the top of the page that it's the new tailnet, and replace the entire
file with [this one](docs/tailnet-policy.hujson).

### 2. Addresses for your apps

Open [DNS](https://console.tailscale.com/admin/dns) and turn on **MagicDNS** and **HTTPS
Certificates**, if they aren't on yet.

### 3. Let Tailarr in

Tailarr needs its own way into your tailnet. Tailscale calls it an OAuth client.
With it, Tailarr can:
- make keys for new devices: its apps, and the people you invite
- see all devices in the tailnet, change their tags, and remove them
- read and change all of your Tailscale rules

Tailscale has no setting that limits this to Tailarr's own part. Tailarr limits itself: it
changes only its own devices and the ones you add to a person, and in your rules only the
lines between its own markers. It's stored on your server, and you can revoke it in Tailscale at any time.

Open [Trust credentials](https://console.tailscale.com/admin/settings/trust-credentials),
choose **Credential**, then **OAuth**. Turn on **Write** for **Devices (Core)**, **Auth Keys**
and **Policy File**. If it asks for Posture Attributes, turn that on, too: Policy File needs
it. When it asks for a tag, choose `tag:tailarr-ctrl`. If it isn't in the list, the lines from
step 1 aren't saved yet. Copy the client ID and the secret, because Tailscale shows the secret
only once.

### If you use the tailnet you have

Tailscale's default rules let every device connect to every other one. Then the devices of people
you invite could connect to your own computers, too. If your rules are like that, the People page in
Tailarr says so, shows what to change, and says what else stops with that. Tailarr never changes
it by itself.

If you wrote your own rules, your devices may not reach Tailarr yet. Then add this line to
`"grants"`:

```jsonc
{"src": ["autogroup:admin"], "dst": ["tag:tailarr"], "ip": ["*"]},
```

## Uninstall

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/uninstall.sh)"
```

This only shows what would be removed. Movies and shows in a folder of this computer stay there. At its
end are the commands that do it. This one keeps the files that Tailarr and your apps have: settings,
accounts, the lists of what is in your libraries, and movies and shows that aren't uploaded yet:

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/scs32/tailarr-server/main/uninstall.sh)" -- --keep-data --yes
```

What isn't uploaded yet is uploaded only after you install Tailarr again.

Without `--keep-data` all of that is deleted, too. Files in cloud storage can't be opened anymore then,
and movies and shows that aren't uploaded yet are lost.

## Tailarr Edge

An app for a machine at home that's always on, like a NAS. It plays your movies and shows, and
it can store them on its own disk, too. You find its setup file and how to use it in
[edge](edge).

## What is in this repository

This repository is the **release surface**: the install and deploy scripts fetched at
install time, and the tailnet policy template. It is generated from the development
repository on each release — please do not send pull requests here, as they will be
overwritten by the next publish.

The controller itself ships as a container image:

- `ghcr.io/scs32/tailarr`
- `ghcr.io/scs32/tailarr-storage`

## Licence

See [LICENSE](LICENSE).

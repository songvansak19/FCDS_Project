---
summary: Always keep docs/SETUP_LOG.md updated in detail after every completed step or milestone in FCDS_Project.
---

# FCDS_Project Documentation Rules

1. **Update `docs/SETUP_LOG.md` Automatically:** After completing any step or significant milestone (VM creation, OS install, network/firewall rule changes, MariaDB/Moodle setup, synthetic data creation, or verification), update `docs/SETUP_LOG.md` immediately without waiting to be asked.
2. **Include Full Detail:** For every logged step, record:
   - Exact commands or UI settings applied.
   - Plain-English explanations of what each command, flag, or configuration setting means.
   - Verified outcomes (IPs, service states, test results, and exact file/storage paths).
3. **Keep Progress & Diagrams Current:**
   - Update the **Progress Checklist** (`[x]` / `[ ]`) to reflect current status and the next step.
   - Add or update Mermaid diagrams whenever a new flow, topology, or service interaction is introduced (double-quoting labels with special characters and avoiding HTML tags).
4. **Maintain the Technical Glossary:**
   - Add any newly introduced technical terms to **Section 10 (Technical Glossary)** using clean `###` headings.
   - Link new and existing glossary terms inline in prose and tables (`[term](#slug)`) outside code/Mermaid blocks, and verify no internal `#anchor` links are broken.
5. **Moodle & Database Lead Focus:** Explicitly document exact data and configuration storage paths (e.g., Moodle web root, `config.php`, `/var/moodledata`, Apache/PHP configs, MariaDB `50-server.cnf`, and `/var/lib/mysql`).

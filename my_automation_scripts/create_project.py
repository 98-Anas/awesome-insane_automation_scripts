#!/usr/bin/env python3
"""Menu-driven state machine for setting up, generating, deploying and
destroying the AWS Landing Zone Terraform environments.

Paths can be changed with environment variables:
  WORK_DIR    where projects live (default: ~/workindir)
  STATE_FILE  where progress is saved (default: WORK_DIR/.terraform_deploy_state.env)
"""
import logging
import os
import re
import subprocess
from enum import Enum, auto

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
ENVIRONMENTS = ("pre-prod", "prod")

class State(Enum):
    SETUP = auto()
    GENERATE = auto()
    DEPLOY = auto()
    DESTROY = auto()

    @classmethod
    def from_string(cls, state_str):
        try:
            return cls[state_str]
        except KeyError:
            logging.warning(f"Invalid state '{state_str}' in state file, defaulting to SETUP")
            return cls.SETUP

class ProjectManager:
    def __init__(self):
        self.automation_script_dir = SCRIPT_DIR
        self.work_dir = os.path.abspath(os.path.expanduser(
            os.environ.get("WORK_DIR", "~/workindir")))
        self.state_file = os.environ.get(
            "STATE_FILE", os.path.join(self.work_dir, ".terraform_deploy_state.env"))
        self.current_state = State.SETUP
        self.selected_env = "none"
        self.project_dir = ""
        self.setup_logging()

    def setup_logging(self):
        logging.basicConfig(
            filename='terraform_deploy.log',
            level=logging.INFO,
            format='%(asctime)s - %(levelname)s - %(message)s'
        )
        logging.info("Initializing Project Manager")

    def load_state(self):
        if os.path.exists(self.state_file):
            with open(self.state_file, 'r') as f:
                for line in f:
                    if line.startswith("DEPLOY_STATE="):
                        state_str = line.strip().split('=')[1]
                        self.current_state = State.from_string(state_str)
                    elif line.startswith("SELECTED_ENV="):
                        self.selected_env = line.strip().split('=', 1)[1]
                    elif line.startswith("PROJECT_DIR="):
                        self.project_dir = line.strip().split('=', 1)[1]
            if self.selected_env not in ENVIRONMENTS:
                self.selected_env = "none"
            # A saved project that is gone or broken means starting over.
            if not (self.project_dir and self.verify_project_structure()):
                self.project_dir = ""
                self.current_state = State.SETUP
            elif self.current_state in (State.DEPLOY, State.DESTROY) and self.selected_env == "none":
                self.current_state = State.GENERATE
        else:
            self.save_state(State.SETUP, "none")

    def save_state(self, state, env):
        self.current_state = state
        self.selected_env = env
        os.makedirs(os.path.dirname(self.state_file) or ".", exist_ok=True)
        with open(self.state_file, 'w') as f:
            f.write(f"DEPLOY_STATE={state.name}\n")
            f.write(f"SELECTED_ENV={env}\n")
            f.write(f"PROJECT_DIR={self.project_dir}\n")

    def verify_project_structure(self):
        if not self.project_dir:
            return False

        required_dirs = [
            "environments/pre-prod",
            "environments/prod",
            "modules/networking",
            "modules/compute",
            "modules/logging"
        ]

        for dir_path in required_dirs:
            if not os.path.exists(os.path.join(self.project_dir, dir_path)):
                logging.warning(f"Missing directory: {dir_path}")
                return False
        return True

    def setup_project(self):
        repo_url = input("Enter Git repository URL to clone (leave empty to create a new directory): ").strip()
        if repo_url:
            if repo_url.startswith("-"):
                print("Invalid repository URL")
                return False
            dir_name = os.path.basename(repo_url.rstrip("/"))
            if dir_name.endswith(".git"):
                dir_name = dir_name[:-4]
            script_args = ["-r", repo_url]
        else:
            dir_name = input("Enter project directory name (e.g. yourprojectname): ").strip()
            script_args = ["-n", dir_name]

        if not PROJECT_NAME_RE.match(dir_name):
            print("Project name must be one folder name: letters, digits, '.', '-' or '_'")
            return False

        project_dir = os.path.join(self.work_dir, dir_name)

        if os.path.exists(project_dir):
            self.project_dir = project_dir
            if self.verify_project_structure():
                logging.info(f"Using existing project at {project_dir}")
                print(f"Using existing project at {project_dir}")
                return True
            if repo_url:
                logging.warning("Project exists but structure is invalid")
                print(f"{project_dir} exists but is not a generated project.")
                self.project_dir = ""
                return False
            # An existing folder by that name gets the template added below.

        logging.info(f"Creating new project at {project_dir}")
        try:
            subprocess.run(
                [os.path.join(self.automation_script_dir, "set_terraform_env.sh"), *script_args],
                check=True,
                env={**os.environ, "WORK_DIR": self.work_dir},
            )
        except (subprocess.CalledProcessError, OSError) as e:
            logging.error(f"Failed to setup project: {e}")
            self.project_dir = ""
            return False
        self.project_dir = project_dir
        return self.verify_project_structure()

    def generate_environment(self, env):
        if env not in ENVIRONMENTS:
            logging.error(f"Invalid environment: {env}")
            return False

        logging.info(f"Generating {env} environment")
        script_path = os.path.join(self.automation_script_dir, f"generate_{env}_templates.sh")

        if not os.path.exists(script_path):
            logging.error(f"Generator script not found: {script_path}")
            return False

        try:
            subprocess.run([script_path, self.project_dir], check=True)
            return self.format_terraform()
        except (subprocess.CalledProcessError, OSError) as e:
            logging.error(f"Failed to generate {env}: {e}")
            return False

    def format_terraform(self):
        logging.info("Formatting Terraform files")
        try:
            subprocess.run(
                ["terraform", "fmt", "-recursive"],
                cwd=self.project_dir,
                check=True
            )
            return True
        except subprocess.CalledProcessError as e:
            logging.error(f"Formatting failed: {e}")
            return False
        except FileNotFoundError:
            logging.error("Terraform command not found")
            return False

    def deploy_environment(self, env):
        if env not in ENVIRONMENTS:
            logging.error(f"Invalid environment: {env}")
            return False

        env_dir = os.path.join(self.project_dir, "environments", env)
        if not os.path.exists(env_dir):
            logging.error(f"Environment directory not found: {env_dir}")
            return False

        logging.info(f"Deploying to {env} environment")

        try:
            # Initialize
            subprocess.run(
                ["terraform", "init", "-input=false", "-backend-config=backend.conf"],
                cwd=env_dir,
                check=True
            )

            # Validate
            subprocess.run(
                ["terraform", "validate"],
                cwd=env_dir,
                check=True
            )

            # Plan
            subprocess.run(
                ["terraform", "plan", "-input=false", "-out=tfplan"],
                cwd=env_dir,
                check=True
            )

            # Apply
            confirm = input(f"Apply changes to {env}? (y/n) ").strip().lower()
            if confirm == 'y':
                subprocess.run(
                    ["terraform", "apply", "tfplan"],
                    cwd=env_dir,
                    check=True
                )
                return True
            return False

        except (subprocess.CalledProcessError, OSError) as e:
            logging.error(f"Deployment failed: {e}")
            return False

    def destroy_environment(self, env):
        if env not in ENVIRONMENTS:
            logging.error(f"Invalid environment: {env}")
            return False

        env_dir = os.path.join(self.project_dir, "environments", env)
        if not os.path.exists(env_dir):
            logging.error(f"Environment directory not found: {env_dir}")
            return False

        logging.info(f"Destroying {env} environment")

        try:
            # Plan destruction
            subprocess.run(
                ["terraform", "plan", "-input=false", "-destroy", "-out=destroy_plan"],
                cwd=env_dir,
                check=True
            )

            # Apply destruction
            confirm = input(f"Destroy ALL resources in {env}? (y/n) ").strip().lower()
            if confirm == 'y':
                subprocess.run(
                    ["terraform", "apply", "destroy_plan"],
                    cwd=env_dir,
                    check=True
                )
                return True
            return False

        except (subprocess.CalledProcessError, OSError) as e:
            logging.error(f"Destruction failed: {e}")
            return False

    def show_menu(self):
        print("\n====================================")
        print(" AWS Landing Zone Deployment Manager ")
        print("====================================")
        print(f" Current State: {self.current_state.name}")
        print(f" Project: {self.project_dir or 'none'}")
        print(f" Environment: {self.selected_env}")
        print("------------------------------------")

        if self.current_state == State.SETUP:
            print("1) Set Up or Choose a Project")
        elif self.current_state == State.GENERATE:
            print("1) Generate Pre-Prod Environment")
            print("2) Generate Prod Environment")
            print("3) Choose a Different Project")
        elif self.current_state == State.DEPLOY:
            print(f"1) Apply {self.selected_env} Environment")
            print("2) Go to Destroy Menu")
            print("3) Generate a Different Environment")
        elif self.current_state == State.DESTROY:
            print(f"1) Destroy {self.selected_env} Environment")
            print("2) Go Back to Deploy Menu")
            print("3) Generate a Different Environment")

        print("\n0) Exit")
        print("====================================")

        choice = input("Select option: ").strip()
        if not choice.isdigit():
            print("Invalid input. Please enter a number.")
            return True
        return self.handle_choice(int(choice))

    def handle_choice(self, choice):
        """Act on one menu choice. Returns False when the user exits."""
        if choice == 0:
            return False

        if self.current_state == State.SETUP:
            if choice == 1:
                if self.setup_project():
                    self.save_state(State.GENERATE, "none")
                else:
                    print("Project setup failed. Check terraform_deploy.log.")
            else:
                print("Invalid option")

        elif self.current_state == State.GENERATE:
            if choice in (1, 2):
                env = ENVIRONMENTS[choice - 1]
                if self.generate_environment(env):
                    self.save_state(State.DEPLOY, env)
                else:
                    print(f"Generating {env} failed. Check terraform_deploy.log.")
            elif choice == 3:
                self.project_dir = ""
                self.save_state(State.SETUP, "none")
            else:
                print("Invalid option")

        elif self.current_state == State.DEPLOY:
            if choice == 1:
                if self.deploy_environment(self.selected_env):
                    self.save_state(State.DESTROY, self.selected_env)
            elif choice == 2:
                self.save_state(State.DESTROY, self.selected_env)
            elif choice == 3:
                self.save_state(State.GENERATE, "none")
            else:
                print("Invalid option")

        elif self.current_state == State.DESTROY:
            if choice == 1:
                if self.destroy_environment(self.selected_env):
                    self.save_state(State.GENERATE, "none")
            elif choice == 2:
                self.save_state(State.DEPLOY, self.selected_env)
            elif choice == 3:
                self.save_state(State.GENERATE, "none")
            else:
                print("Invalid option")

        return True

    def run(self):
        self.load_state()
        try:
            while self.show_menu():
                pass
        except (KeyboardInterrupt, EOFError):
            print()
        logging.info("Exiting Project Manager")

if __name__ == "__main__":
    print("Run 'tail -f terraform_deploy.log' in another terminal to monitor logs")
    manager = ProjectManager()
    manager.run()
